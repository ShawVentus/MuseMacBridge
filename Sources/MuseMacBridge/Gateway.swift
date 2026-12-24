import Foundation
import CryptoKit

/// The paired host owns WeChat, its polling cursor and the existing accessible
/// window helper. Only this small JSON protocol crosses the private pipes.
enum Gateway {
    struct Row: Codable {
        let p: String
        let r: String
        var AXTitle: String?
        var AXValue: String?
        var AXPlaceholderValue: String?
        var enabled: Bool?
    }
    struct Request: Codable {
        let op: String
        var rows: [Row]?
        var cursor: [String]?
        var text: String?
    }
    struct Response: Codable {
        var ok = true
        var error: String?
        var path: String?
        var text: String?
        var cursor: [String]?
        var signature: String?
        var replies: [[String]]?
        var version: String?
    }
    static func digest(_ s: String) -> String {
        SHA256.hash(data: Data(s.utf8)).map { String(format:"%02x",$0) }.joined()
    }
    static func evaluate(_ req: Request) throws -> Response {
        if req.op == "ping" { return Response(version:"0.1.2") }
        guard let rows = req.rows, rows.count < 1600, let cursor = req.cursor,
              (2...12).contains(cursor.count) else { throw MuseFailure.thread }
        let layout = try rows.map { row -> MuseRow in
            let path = row.p.split(separator:".").compactMap { Int($0) }
            guard !path.isEmpty && path.count <= 38 else { throw MuseFailure.window }
            return MuseRow(path,row.r,title:row.AXTitle ?? "",value:row.AXValue ?? "")
        }
        let items = try MuseLayout.entries(layout)
        let keys = items.map { digest(($0.isUser ? "user:" : "assistant:") + $0.text) }
        // Host keeps at most 12 fingerprints. Allow older bubbles to scroll
        // off screen, but never select an ambiguous boundary.
        var end: Int?
        for n in stride(from:min(cursor.count,keys.count),through:2,by:-1) {
            let indices = (n...keys.count).filter { keys[($0-n)..<$0].elementsEqual(cursor.suffix(n)) }
            if indices.count > 1 { throw MuseFailure.thread }
            if let last = indices.first { end = last; break }
        }
        guard let end else { throw MuseFailure.thread }
        if req.op == "scan" {
            let replies = items.dropFirst(end).filter { !$0.isUser }.map { chunks("【Muse】" + $0.text) }
            return Response(cursor:Array(keys.suffix(12)),signature:digest(keys.joined(separator:":")),replies:replies)
        }
        let inputs = rows.filter { $0.r == "AXTextArea" && $0.AXTitle == "Message" && $0.enabled == true }
        guard inputs.count == 1 else { throw MuseFailure.window }
        let input = inputs[0]
        let fragments = rows.filter { $0.r == "AXStaticText" && $0.p.hasPrefix(input.p+".") }.compactMap(\.AXValue)
        let value = req.text ?? ""
        guard ["check","prepare","confirm"].contains(req.op) else { throw MuseFailure.verify }
        if req.op != "check" {
            _ = try MuseLayout.chunks(value)
            guard value.utf16.count <= 3000 else { throw MuseFailure.tooLong }
        }
        if rows.contains(where: { $0.r=="AXButton" && ["Stop","Stop generating","Stop responding"].contains($0.AXTitle ?? "") }) {
            throw MuseFailure.busy
        }
        try MuseLayout.verifyInput(value:input.AXValue ?? "",fragments:fragments,
                                   expected:req.op=="confirm" ? value : "",placeholder:input.AXPlaceholderValue)
        if req.op == "confirm" {
            let send = rows.filter { $0.r=="AXButton" && $0.enabled == true && $0.AXTitle=="Send" }
            guard send.count == 1 else { throw MuseFailure.verify }
            return Response(path:send[0].p)
        }
        return Response(path:input.p,text:value)
    }
    static func run() {
        do {
            let data = FileHandle.standardInput.readDataToEndOfFile()
            guard data.count <= 4_194_304 else { throw MuseFailure.tooLong }
            let response = try evaluate(JSONDecoder().decode(Request.self,from:data))
            FileHandle.standardOutput.write(try JSONEncoder().encode(response))
        } catch {
            let reason = (error as? MuseFailure).map { String(describing:$0) } ?? "invalid"
            let output = Response(ok:false,error:reason)
            if let data = try? JSONEncoder().encode(output) { FileHandle.standardOutput.write(data) }
        }
    }
}
