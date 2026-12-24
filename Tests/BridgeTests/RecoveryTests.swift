import Foundation
import Testing
@testable import MuseMacBridge

private actor OfflineWindow: ChatWindow {
    let origin = MuseEntry(isUser:false, text:"开始")
    var changes = 0
    var fail = false
    func bindMain() -> [MuseEntry] { [origin] }
    func snapshot(anchor: [MuseEntry]) throws -> [MuseEntry] {
        guard !fail else { throw MuseFailure.window }
        changes += 1
        let current = [origin, MuseEntry(isUser:false,text:changes == 1 ? "片段" : "完整文本")]
        guard MuseLayout.continues(anchor, current) else { throw MuseFailure.thread }
        return current
    }
    func loseWindow() { fail = true }
    func submit(_ text:String,anchor:[MuseEntry]) throws { throw MuseFailure.draft }
}

private actor MockSession {
    var delivered = [String]()
    var expire = false
    func revoke() {expire = true}
    func answer(_ request:URLRequest) async throws -> (Data,Int) {
        if request.url?.lastPathComponent == "sendmessage" {
            let body = try #require(try JSONSerialization.jsonObject(with: request.httpBody!) as? [String:Any])
            let msg = try #require(body["msg"] as? [String:Any])
            let items = try #require(msg["item_list"] as? [[String:Any]])
            let item = try #require(items.first?["text_item"] as? [String:String])
            delivered.append(try #require(item["text"]))
        } else {
            if expire {return (Data(#"{"ret":-14}"#.utf8),200)}
            try await Task.sleep(for:.milliseconds(25))
        }
        return (Data(#"{"ret":0}"#.utf8),200)
    }
}

private func dummy() -> Binding {
    Binding(account:WXAccount(user:"owner",bot:"mock",token:"sample",base:"https://ilinkai.weixin.qq.com"),context:"sample")
}
@MainActor private func boot(_ window: OfflineWindow,_ session: MockSession) -> Controller {
    let c = Controller(client:Weixin { try await session.answer($0) },window:{window},save:{_ in},interval:.milliseconds(40))
    c.useBinding(dummy()); c.isolate=true; c.consent=true; c.connect()
    return c
}

@Test @MainActor func streamIsNotHistoryAndWindowLossPauses() async throws {
    let w = OfflineWindow(), server = MockSession(), c = boot(w,server)
    defer {c.pause()}
    try await Task.sleep(for:.milliseconds(500))
    #expect(await server.delivered == ["完整文本"])
    #expect(c.enabled)
    await w.loseWindow()
    try await Task.sleep(for:.milliseconds(500))
    #expect(!c.enabled)
    #expect(!c.consent)
    #expect(await server.delivered.count == 1)
}
@Test @MainActor func disabledByExpiredBinding() async throws {
    let w = OfflineWindow(), server = MockSession()
    await server.revoke()
    let c = boot(w,server)
    try await Task.sleep(for:.milliseconds(300))
    #expect(!c.enabled && !c.consent && c.notice.contains("失效"))
    #expect(await server.delivered.isEmpty)
}
@Test @MainActor func cancelLoginWhileWaitingForCode() async throws {
    let wx = Weixin { req in
        if req.url?.lastPathComponent == "get_bot_qrcode" {
            return (Data(#"{"qrcode":"test","qrcode_img_content":"https://liteapp.weixin.qq.com/q/demo"}"#.utf8),200)
        }
        try await Task.sleep(for:.milliseconds(90))
        return (Data(#"{"status":"need_verifycode"}"#.utf8),200)
    }
    let c = Controller(client:wx,window:{OfflineWindow()},save:{ _ in Issue.record("Unexpected storage") })
    c.useBinding(nil);c.isolate=true;c.scan()
    for _ in 0..<50 {
        if c.askingPIN && c.qr != nil {break}
        try await Task.sleep(for:.milliseconds(60))
    }
    #expect(c.askingPIN && c.qr != nil)
    c.pin = "123"; c.home()
    try await Task.sleep(for:.milliseconds(100))
    #expect(!c.askingPIN && c.qr == nil && c.pin.isEmpty && !c.working && !c.hasBinding)
}
@Test func restoredCursorStillFiltersDuplicate() throws {
    var b = dummy()
    checkTrue(b.accept("one"))
    b.cursor = "position"
    var saved = try JSONDecoder().decode(Binding.self,from:JSONEncoder().encode(b))
    checkFalse(saved.accept("one"))
    checkTrue(saved.accept("two"))
    #expect(saved.cursor=="position")
}
@Test func noEvidenceForAmbiguousHistory() throws {
    let a = MuseEntry(isUser:false,text:"一样")
    var m = Mirror([a])
    checkError(try m.observe([a,MuseEntry(isUser:true,text:"旧问题"),a]))
}

@Test func unrelatedThreadWithIdenticalOpeningIsRejected() {
    let opening = MuseEntry(isUser:false,text:"欢迎",marker:UUID())
    let other = MuseEntry(isUser:false,text:"欢迎",marker:UUID())
    let secret = MuseEntry(isUser:false,text:"另一个对话",marker:UUID())
    var mirror = Mirror([opening])
    checkFalse(MuseLayout.matches([opening],[other]))
    checkFalse(MuseLayout.continues([opening],[other,secret]))
    checkError(try mirror.observe([other,secret]))
    checkError(try mirror.observe([other,secret]))
}
