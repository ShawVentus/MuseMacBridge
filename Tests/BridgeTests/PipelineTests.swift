import Foundation
import Testing
@testable import MuseMacBridge

private actor SampleWindow: ChatWindow {
    var entries = [MuseEntry(isUser: false,text:"开始前的旧消息")]
    var inputs = [String]()
    func bindMain() -> [MuseEntry] { entries }
    func snapshot(anchor:[MuseEntry]) -> [MuseEntry] { entries }
    func submit(_ text:String, anchor:[MuseEntry]) throws {
        guard MuseLayout.matches(anchor,entries) else { throw MuseFailure.thread }
        inputs.append(text)
        entries.append(MuseEntry(isUser:true,text:text))
        entries.append(MuseEntry(isUser:false,text:"回信" + text))
    }
    func proactive() { entries.append(MuseEntry(isUser:false,text:"主动提醒")) }
}
private actor Simulation {
    var sent = [String]()
    var first = true
    func request(_ request:URLRequest) async throws -> (Data,Int) {
        if request.url?.lastPathComponent == "sendmessage" {
            let body = try JSONSerialization.jsonObject(with:request.httpBody!) as! [String:Any]
            let message = body["msg"] as! [String:Any]
            let item = (message["item_list"] as! [[String:Any]])[0]
            sent.append((item["text_item"] as! [String:String])["text"]!)
            return (Data("{\"ret\":0}".utf8),200)
        }
        guard request.url?.lastPathComponent == "getupdates" else { throw WXError.rejected }
        if !first {
            try await Task.sleep(for:.milliseconds(200))
            return (Data("{}".utf8),200)
        }
        first = false
        let now = Int64(Date().timeIntervalSince1970*1000)+1
        let items:[[String:Any]] = ["旧","甲","甲","乙"].map { t in
            ["message_id":t,"from_user_id":"local","context_token":"mock","message_type":1,
             "create_time_ms": t == "旧" ? 1 : now,
             "item_list":[["type":1,"text_item":["text":t]]]]
        }
        return (try JSONSerialization.data(withJSONObject:["get_updates_buf":"buf","msgs":items]),200)
    }
}

@Test @MainActor func isolatedPipeline() async throws {
    let server = Simulation(), window = SampleWindow()
    let mock = Weixin { try await server.request($0) }
    let app = Controller(client:mock, window:{ window }, save:{ _ in }, interval:.milliseconds(35))
    app.useBinding(Binding(account:WXAccount(user:"local",bot:"demo",token:"test",base:"https://ilinkai.weixin.qq.com")))
    app.connect()
    #expect(!app.enabled && !app.working)
    app.isolate = true; app.consent = true; app.connect()
    for _ in 0..<100 {
        if app.forwarded == 2 { break }
        try await Task.sleep(for:.milliseconds(40))
    }
    #expect(await window.inputs == ["甲","乙"])
    #expect(await server.sent == ["回信甲","回信乙"])
    await window.proactive()
    try await Task.sleep(for:.milliseconds(300))
    #expect(await server.sent == ["回信甲","回信乙","主动提醒"])
    app.pause()
    await window.proactive()
    try await Task.sleep(for:.milliseconds(200))
    #expect(await server.sent.count == 3)
    #expect(!app.enabled)
}
