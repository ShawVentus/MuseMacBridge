import Foundation
import Testing
private func XCTAssertEqual<T: Equatable>(_ a: T, _ b: T, source: SourceLocation = #_sourceLocation) {
    #expect(a == b, sourceLocation: source)
}
private func XCTAssertTrue(_ ok: Bool, source: SourceLocation = #_sourceLocation) {
    #expect(ok, sourceLocation: source)
}
private func XCTAssertNil<T>(_ value: T?, source: SourceLocation = #_sourceLocation) {
    #expect(value == nil, sourceLocation: source)
}
private func XCTUnwrap<T>(_ value: T?, source: SourceLocation = #_sourceLocation) throws -> T {
    try #require(value, sourceLocation: source)
}
private func XCTFail(_ message: String = "Unexpected success", source: SourceLocation = #_sourceLocation) {
    Issue.record(Comment(rawValue: message), sourceLocation: source)
}
@testable import MuseMacBridge

final class WeixinTests {
    private let account = WXAccount(user: "owner", bot: "bot", token: "test", base: "https://ilinkai.weixin.qq.com")

    @Test
    func testQRVerificationAndBinding() async throws {
        let wx = Weixin { req in
            XCTAssertNil(req.value(forHTTPHeaderField: "Authorization"))
            XCTAssertEqual(req.url?.scheme, "https")
            if req.url?.lastPathComponent == "get_bot_qrcode" {
                XCTAssertEqual(req.httpMethod, "POST")
                XCTAssertEqual(req.url?.query, "bot_type=3")
                return (Data(#"{"qrcode":"a+b&c","qrcode_img_content":"https://liteapp.weixin.qq.com/q/demo"}"#.utf8), 200)
            }
            XCTAssertEqual(req.httpMethod, "GET")
            XCTAssertTrue(req.url?.query?.contains("qrcode=a%2Bb%26c") == true)
            if req.url?.query?.contains("verify_code=0012") == true {
                return (Data(#"{"status":"confirmed","ilink_bot_id":"bot","ilink_user_id":"owner","bot_token":"test"}"#.utf8), 200)
            }
            return (Data(#"{"status":"need_verifycode"}"#.utf8), 200)
        }
        let bound = try await wx.login(qr: { XCTAssertEqual($0, "https://liteapp.weixin.qq.com/q/demo") }, verify: { "0012" })
        XCTAssertEqual(bound.user, account.user)
        XCTAssertEqual(bound.bot, account.bot)
        XCTAssertEqual(bound.base, account.base)
    }

    @Test
    func testOnlyOwnerDirectMessagesAndLosslessID() async throws {
        let wx = Weixin { req in
            XCTAssertEqual(req.url?.lastPathComponent, "getupdates")
            XCTAssertEqual(req.value(forHTTPHeaderField: "Authorization"), "Bearer test")
            return (Data(#"""
            {"ret":0,"get_updates_buf":"new","msgs":[
              {"message_id":18446744073709551615,"create_time_ms":1700000000123,"message_type":1,"from_user_id":"owner","to_user_id":"bot","context_token":"ok","item_list":[{"type":1,"text_item":{"text":"收到"}}]},
              {"message_id":"image","message_type":1,"from_user_id":"owner","context_token":"media","item_list":[{"type":2}]},
              {"message_id":"other","message_type":1,"from_user_id":"stranger","context_token":"x"},
              {"message_id":"echo","message_type":2,"from_user_id":"owner","context_token":"x"},
              {"message_id":"group","message_type":1,"from_user_id":"owner","group_id":"chat","context_token":"x"},
              {"message_id":"wrongbot","message_type":1,"from_user_id":"owner","to_user_id":"other","context_token":"x"},
              {"message_id":"missing","message_type":1,"from_user_id":"owner"}
            ]}
            """#.utf8), 200)
        }
        let batch = try await wx.poll(account, cursor: "")
        XCTAssertEqual(batch.cursor, "new")
        XCTAssertEqual(batch.messages.map(\.id), ["18446744073709551615", "image"])
        XCTAssertEqual(batch.messages.first?.sentAt, Date(timeIntervalSince1970: 1700000000.123))
        XCTAssertEqual(batch.messages.first?.text, "收到")
        XCTAssertNil(batch.messages.last?.text)
        XCTAssertNil(batch.messages.last?.sentAt)
    }

    @Test
    func testDisallowUntrustedEndpoints() async {
        let wx = Weixin { _ in XCTFail("Invalid host must be blocked locally"); throw WXError.unavailable }
        for base in ["http://ilinkai.weixin.qq.com", "https://ilinkai.weixin.qq.com.fake.invalid",
                     "https://fake.invalid@ilinkai.weixin.qq.com", "https://ilinkai.weixin.qq.com:8443",
                     "https://ilinkai.weixin.qq.com/other"] {
            let bad = WXAccount(user: "owner", bot: "bot", token: "test", base: base)
            do { _ = try await wx.poll(bad, cursor: ""); XCTFail() }
            catch { XCTAssertEqual(error as? WXError, .rejected) }
        }
    }

    @Test
    func testSendingAndErrorClassification() async throws {
        let wx = Weixin { req in
            XCTAssertEqual(req.url?.lastPathComponent, "sendmessage")
            let body = try JSONSerialization.jsonObject(with: XCTUnwrap(req.httpBody)) as? [String: Any]
            let msg = try XCTUnwrap(body?["msg"] as? [String: Any])
            XCTAssertEqual(msg["to_user_id"] as? String, "owner")
            XCTAssertEqual(msg["context_token"] as? String, "context")
            XCTAssertEqual(msg["message_type"] as? Int, 2)
            return (Data(#"{"ret":0}"#.utf8), 200)
        }
        try await wx.send("reply", to: account, context: "context")
        let cases: [(String, WXError)] = [(#"{"errcode":-14}"#, .expired),
            (#"{"ret":1,"errmsg":"private"}"#, .rejected), ("not JSON", .unavailable), ("{}", .unavailable)]
        for (data, expected) in cases {
            let client = Weixin { _ in (Data(data.utf8), 200) }
            do { try await client.send("reply", to: account, context: "context"); XCTFail() }
            catch { XCTAssertEqual(error as? WXError, expected) }
        }
    }

    @Test
    func testTimeoutPreservesCursorButDoesNotConfirmSend() async throws {
        let wx = Weixin { _ in throw URLError(.timedOut) }
        let batch = try await wx.poll(account, cursor: "existing")
        XCTAssertEqual(batch.cursor, "existing")
        XCTAssertTrue(batch.messages.isEmpty)
        do { try await wx.send("reply", to: account, context: "context"); XCTFail() }
        catch { XCTAssertEqual(error as? WXError, .unavailable) }
    }
}
