import Foundation
import Testing
@testable import MuseMacBridge

private actor AuditWindow: ChatWindow {
    var entries = [MuseEntry(isUser: false,text:"开始前的旧消息")]
    var inputs = [String]()
    let body: String
    init(_ body:String = String(repeating:"A",count:1700)+"尾段") { self.body = body }
    func bindMain() -> [MuseEntry] { entries }
    func snapshot(anchor:[MuseEntry]) -> [MuseEntry] { entries }
    func submit(_ text:String, anchor:[MuseEntry]) throws {
        guard MuseLayout.matches(anchor,entries) else { throw MuseFailure.thread }
        inputs.append(text)
        entries.append(MuseEntry(isUser:true,text:text))
        entries.append(MuseEntry(isUser:false,text:body))
    }
    func proactive() { entries.append(MuseEntry(isUser:false,text:"主动提醒")) }
}
private actor AuditNetwork {
    var sent = [String]()
    var first = true
    var refresh = false
    let fail:Int
    let reject:Bool
    init(fail:Int = 1,reject:Bool = false) { self.fail = fail; self.reject = reject }
    func renew() { refresh = true }
    func request(_ request:URLRequest) async throws -> (Data,Int) {
        if request.url?.lastPathComponent == "sendmessage" {
            let body = try JSONSerialization.jsonObject(with:request.httpBody!) as! [String:Any]
            let message = body["msg"] as! [String:Any]
            let item = (message["item_list"] as! [[String:Any]])[0]
            sent.append((item["text_item"] as! [String:String])["text"]!)
            if sent.count == fail {
                if reject { return (Data(#"{"ret":-2}"#.utf8),200) }
                throw URLError(.timedOut)
            }
            return (Data("{\"ret\":0}".utf8),200)
        }
        guard request.url?.lastPathComponent == "getupdates" else { throw WXError.rejected }
        if refresh {
            refresh = false
            let now = Int64(Date().timeIntervalSince1970 * 1000)
            let msg:[String:Any] = ["message_id":"refresh","from_user_id":"local","context_token":"new","message_type":1,"create_time_ms":now,"item_list":[["type":2]]]
            return (try JSONSerialization.data(withJSONObject:["get_updates_buf":"new","msgs":[msg]]),200)
        }
        if !first {
            try await Task.sleep(for:.milliseconds(200))
            return (Data("{}".utf8),200)
        }
        first = false
        let now = Int64(Date().timeIntervalSince1970*1000)+1
        let items:[[String:Any]] = ["甲"].map { t in
            ["message_id":t,"from_user_id":"local","context_token":"mock","message_type":1,
             "create_time_ms": t == "旧" ? 1 : now,
             "item_list":[["type":1,"text_item":["text":t]]]]
        }
        return (try JSONSerialization.data(withJSONObject:["get_updates_buf":"buf","msgs":items]),200)
    }
}

@Test @MainActor func auditPartialSend() async throws {
    let server = AuditNetwork(), window = AuditWindow()
    let mock = Weixin { try await server.request($0) }
    let app = Controller(client:mock, window:{ window }, save:{ _ in }, interval:.milliseconds(35))
    app.useBinding(Binding(account:WXAccount(user:"local",bot:"demo",token:"test",base:"https://ilinkai.weixin.qq.com")))
    app.connect()
    #expect(!app.enabled && !app.working)
    app.isolate = true; app.consent = true; app.connect()

    try await Task.sleep(for:.milliseconds(700))
    app.pause()
    let parts = await server.sent
    #expect(app.forwarded == 0)
    #expect(parts.count == 1)
}
@Test func auditSameReply() throws {
    // Reproduce the same visible strings through the real AX row parser.
    let initialID = UUID(), replyID = UUID()
    func answer(_ index: Int, _ id: UUID) -> [MuseRow] {
        var marker = MuseRow([1,0,index,1,0], "AXPopUpButton", title: "React")
        marker.marker = id
        return [MuseRow([1,0,index,0],"AXStaticText",value:"好的"),marker]
    }
    let start = [MuseRow([0],"AXButton",title:"Main chat"), MuseRow([1],"AXGroup",title:"Chat thread")] + answer(1,initialID)
    let next = start + [MuseRow([1,0,2,0],"AXStaticText",value:"You:"), MuseRow([1,0,2,1],"AXStaticText",value:"明白了吗")] + answer(3,replyID)
    var m = try Mirror(MuseLayout.entries(start))
    let visible = try MuseLayout.entries(next)
    #expect(visible.map(\.text) == ["好的","明白了吗","好的"])
    _ = try m.observe(visible)
    #expect(try m.observe(visible) == ["好的"])
    #expect(try m.observe(visible).isEmpty)
}

@Test func sameAnswerWithVerifiedNodes() throws {
    let old = MuseEntry(isUser:false,text:"好的",marker:UUID())
    let q = MuseEntry(isUser:true,text:"继续",marker:UUID())
    let fresh = MuseEntry(isUser:false,text:old.text,marker:UUID())
    var mirror = Mirror([old])
    let next = [old,q,fresh]
    #expect(try mirror.observe(next).isEmpty)
    #expect(try mirror.observe(next) == [fresh.text])
    #expect(try mirror.observe(next).isEmpty)
    #expect(MuseLayout.confirmed(q.text,after:[old],in:next))
}

@Test func historyPrependedWhileRepeating() throws {
    let old = MuseEntry(isUser:false,text:"好的",marker:UUID())
    let q = MuseEntry(isUser:true,text:"继续",marker:UUID())
    let earlier = MuseEntry(isUser:false,text:old.text,marker:UUID())
    var mirror = Mirror([old])
    let loaded = [earlier,q,old]
    #expect(try mirror.observe(loaded).isEmpty)
    #expect(try mirror.observe(loaded).isEmpty)
    var ambiguous = Mirror([old])
    checkError(try ambiguous.observe([earlier,q,MuseEntry(isUser:false,text:"好的",marker:UUID())]))
}

@Test func repeatWithoutUserMessage() throws {
    let r = MuseEntry(isUser:false,text:"提醒",marker:UUID())
    let next = [r,MuseEntry(isUser:false,text:r.text,marker:UUID())]
    var m = Mirror([r])
    #expect(try m.observe(next).isEmpty)
    #expect(try m.observe(next) == ["提醒"])
    #expect(try m.observe(next).isEmpty)
}

@MainActor private func connected(_ server: AuditNetwork,_ window: AuditWindow) -> Controller {
    let app = Controller(client:Weixin { try await server.request($0) },window:{ window },save:{ _ in },interval:.milliseconds(30))
    app.useBinding(Binding(account:WXAccount(user:"local",bot:"demo",token:"test",base:"https://ilinkai.weixin.qq.com")))
    app.isolate = true; app.consent = true; app.connect()
    return app
}

@Test @MainActor func middleTimeoutDropsOnlyFailedMessage() async throws {
    let a = String(repeating:"A",count:1700), b = String(repeating:"B",count:1700)
    let net = AuditNetwork(fail:2), window = AuditWindow(a+b+"尾段")
    let app = connected(net,window); defer { app.pause() }
    try await Task.sleep(for:.milliseconds(450))
    #expect(await net.sent == [a,b])
    #expect(app.forwarded == 0)
    await window.proactive()
    try await Task.sleep(for:.milliseconds(350))
    #expect(await net.sent == [a,b,"主动提醒"])
    #expect(app.forwarded == 1)
}

@Test @MainActor func allPartsAcceptedCountAsOne() async throws {
    let a = String(repeating:"A",count:1700)
    let net = AuditNetwork(fail:0), window = AuditWindow(a+"尾段")
    let app = connected(net,window); defer { app.pause() }
    try await Task.sleep(for:.milliseconds(500))
    #expect(await net.sent == [a,"尾段"])
    #expect(app.forwarded == 1)
}

@Test @MainActor func explicitRejectionResumesFromRejectedPart() async throws {
    let a = String(repeating:"A",count:1700), b = String(repeating:"B",count:1700)
    let net = AuditNetwork(fail:2,reject:true), window = AuditWindow(a+b+"尾段")
    let app = connected(net,window); defer { app.pause() }
    try await Task.sleep(for:.milliseconds(350))
    #expect(await net.sent == [a,b])
    #expect(app.forwarded == 0)
    await net.renew()
    try await Task.sleep(for:.seconds(2))
    #expect(Array((await net.sent).prefix(4)) == [a,b,b,"尾段"])
    #expect(app.forwarded == 1)
}
