import Foundation

struct WXAccount: Codable, Sendable {
    let user: String
    let bot: String
    let token: String
    let base: String
}

struct WXMessage: Sendable {
    let id: String
    let text: String?
    let context: String
    let sentAt: Date?
}

struct WXBatch: Sendable {
    let cursor: String
    let messages: [WXMessage]
}

enum WXError: Error { case expired, rejected, unavailable }

private final class WXRedirectPolicy: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

actor Weixin {
    typealias Transport = @Sendable (URLRequest) async throws -> (Data, Int)
    private typealias Object = [String: Any]
    private let transport: Transport
    private let origin = "https://ilinkai.weixin.qq.com"
    private let info = ["channel_version": "0.7.0", "bot_agent": "MuseMacBridge/0.1.2"]

    init() {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.httpShouldSetCookies = false
        let session = URLSession(configuration: config)
        transport = { request in
            let (data, response) = try await session.data(for: request, delegate: WXRedirectPolicy())
            guard let http = response as? HTTPURLResponse else { throw WXError.unavailable }
            return (data, http.statusCode)
        }
    }

    init(transport: @escaping Transport) { self.transport = transport }

    private static func host(_ value: String, qr: Bool = false) throws -> String {
        guard let parts = URLComponents(string: value),
              parts.scheme == "https", parts.user == nil, parts.password == nil,
              parts.port == nil, parts.fragment == nil || qr,
              let host = parts.host?.lowercased(), parts.percentEncodedHost?.lowercased() == host,
              host.hasSuffix(".weixin.qq.com") || host == "weixin.qq.com",
              host.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 46 }),
              qr || (parts.query == nil && ["", "/"].contains(parts.path) && host.hasPrefix("ilink")),
              parts.url != nil else { throw WXError.rejected }
        return host
    }

    private func request(_ endpoint: String, base: String, query: [URLQueryItem] = [],
                         body: Object? = nil, token: String? = nil, timeout: TimeInterval = 20) async throws -> Object {
        try Task.checkCancellation()
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = try Self.host(base)
        parts.path = "/ilink/bot/" + endpoint
        if !query.isEmpty {
            parts.queryItems = query
            parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        guard let url = parts.url else { throw WXError.rejected }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        req.setValue("bot", forHTTPHeaderField: "iLink-App-Id")
        req.setValue("1792", forHTTPHeaderField: "iLink-App-ClientVersion") // iLink SDK 0.7.0
        if let body {
            req.httpMethod = "POST"
            req.httpBody = try? JSONSerialization.data(withJSONObject: body)
            guard req.httpBody != nil else { throw WXError.unavailable }
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue("ilink_bot_token", forHTTPHeaderField: "AuthorizationType")
            let uin = String(UInt32.random(in: .min ... .max))
            req.setValue(Data(uin.utf8).base64EncodedString(), forHTTPHeaderField: "X-WECHAT-UIN")
        }
        if let token {
            guard !token.isEmpty, token.utf8.allSatisfy({ (33...126).contains($0) }) else { throw WXError.expired }
            req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        }
        let result: (Data, Int)
        do { result = try await transport(req) }
        catch {
            try Task.checkCancellation()
            if (error as? URLError)?.code == .timedOut {
                if endpoint == "get_qrcode_status" { return ["status": "wait"] }
                if endpoint == "getupdates" { return ["msgs": []] }
            }
            throw WXError.unavailable
        }
        try Task.checkCancellation()
        let (data, status) = result
        if status == 401 && token != nil { throw WXError.expired }
        if [400, 403, 422, 429].contains(status) { throw WXError.rejected }
        guard (200..<300).contains(status),
              let json = try? JSONSerialization.jsonObject(with: data) as? Object else { throw WXError.unavailable }
        let codes = try ["ret", "errcode"].compactMap { key -> Int? in
            guard let value = json[key] else { return nil }
            guard let code = Self.stringID(value).flatMap(Int.init) else { throw WXError.unavailable }
            return code
        }
        if codes.contains(-14) { throw WXError.expired }
        if codes.contains(where: { $0 != 0 }) { throw WXError.rejected }
        return json
    }

    func login(qr: @Sendable (String) -> Void,
               verify: @Sendable () async throws -> String) async throws -> WXAccount {
        let start = try await request("get_bot_qrcode", base: origin, query: [.init(name: "bot_type", value: "3")],
                                      body: ["local_token_list": [String]()])
        guard let key = start["qrcode"] as? String, !key.isEmpty,
              let content = start["qrcode_img_content"] as? String else { throw WXError.unavailable }
        _ = try Self.host(content, qr: true)
        qr(content)
        var base = origin
        var code: String?
        var tries = 0
        let deadline = ContinuousClock.now + .seconds(300)
        while ContinuousClock.now < deadline {
            var query = [URLQueryItem(name: "qrcode", value: key)]
            if let code { query.append(.init(name: "verify_code", value: code)) }
            let response = try await request("get_qrcode_status", base: base, query: query, timeout: 35)
            switch response["status"] as? String {
            case "confirmed":
                guard let bot = response["ilink_bot_id"] as? String, !bot.isEmpty,
                      let user = response["ilink_user_id"] as? String, !user.isEmpty,
                      let token = response["bot_token"] as? String, !token.isEmpty else { throw WXError.rejected }
                let host = try Self.host(response["baseurl"] as? String ?? base)
                return WXAccount(user: user, bot: bot, token: token, base: "https://" + host)
            case "scaned_but_redirect":
                guard let redirect = response["redirect_host"] as? String else { throw WXError.rejected }
                base = "https://" + (try Self.host("https://" + redirect))
            case "need_verifycode":
                tries += 1
                guard tries <= 3 else { throw WXError.rejected }
                let input: String
                do { input = try await verify().trimmingCharacters(in: .whitespacesAndNewlines) }
                catch { try Task.checkCancellation(); throw WXError.rejected }
                guard (1...16).contains(input.utf8.count), input.utf8.allSatisfy({ (48...57).contains($0) }) else {
                    throw WXError.rejected
                }
                code = input
                continue
            case "scaned": code = nil
            case "wait": break
            case "expired": throw WXError.expired
            case "verify_code_blocked", "binded_redirect", "cancelled": throw WXError.rejected
            default: throw WXError.unavailable
            }
            try await Task.sleep(for: .milliseconds(650))
        }
        throw WXError.expired
    }

    // iLink message IDs are uint64, sometimes serialized as decimal strings.
    private static func stringID(_ value: Any?) -> String? {
        if let text = value as? String { return text.isEmpty ? nil : text }
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        return number.stringValue
    }

    private static func parse(_ msg: Object, account: WXAccount) -> WXMessage? {
        guard msg["from_user_id"] as? String == account.user,
              (msg["to_user_id"] == nil || msg["to_user_id"] as? String == account.bot),
              stringID(msg["message_type"]) == "1",
              (msg["room_id"] == nil || msg["room_id"] as? String == ""),
              (msg["group_id"] == nil || msg["group_id"] as? String == ""),
              (msg["delete_time_ms"] == nil || stringID(msg["delete_time_ms"]) == "0"),
              let context = msg["context_token"] as? String, !context.isEmpty else { return nil }
        let items = msg["item_list"] as? [Object] ?? []
        guard let id = stringID(msg["message_id"]) ?? items.compactMap({ stringID($0["msg_id"]) }).first else { return nil }
        let texts = items.compactMap { item -> String? in
            guard stringID(item["type"]) == "1" else { return nil }
            return (item["text_item"] as? Object)?["text"] as? String
        }
        let text = texts.joined(separator: "\n")
        let ms = stringID(msg["create_time_ms"]).flatMap(Int64.init)
        let date = ms.flatMap { $0 > 0 ? Date(timeIntervalSince1970: Double($0) / 1000) : nil }
        return WXMessage(id: id, text: texts.count == items.count && !text.isEmpty ? text : nil,
                         context: context, sentAt: date)
    }

    func poll(_ account: WXAccount, cursor: String) async throws -> WXBatch {
        let response = try await request("getupdates", base: account.base,
                                         body: ["base_info": info, "get_updates_buf": cursor],
                                         token: account.token, timeout: 40)
        let next = response["get_updates_buf"] as? String ?? ""
        let raw = response["msgs"] ?? [Object]()
        guard let messages = raw as? [Object] else { throw WXError.unavailable }
        return WXBatch(cursor: next.isEmpty ? cursor : next,
                       messages: messages.compactMap { Self.parse($0, account: account) })
    }

    func send(_ text: String, to account: WXAccount, context: String) async throws {
        guard !context.isEmpty, !text.isEmpty, !account.user.isEmpty else { throw WXError.rejected }
        let item: Object = ["type": 1, "text_item": ["text": text]]
        let msg: Object = ["from_user_id": "", "to_user_id": account.user,
                           "client_id": UUID().uuidString, "message_type": 2, "message_state": 2,
                           "context_token": context, "item_list": [item]]
        let result = try await request("sendmessage", base: account.base,
                                       body: ["base_info": info, "msg": msg], token: account.token)
        guard result["ret"] != nil || result["errcode"] != nil || Self.stringID(result["message_id"]) != nil else {
            throw WXError.unavailable
        }
    }
}
