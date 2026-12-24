import Foundation
import Security

/// Cursor of the visible conversation, never written to disk. A reply must
/// survive two consecutive observations before it can be sent.
struct Mirror {
    private(set) var anchor: [MuseEntry]
    private var candidate: [MuseEntry]?
    init(_ entries: [MuseEntry]) { anchor = Array(entries.suffix(14)) }

    mutating func observe(_ entries: [MuseEntry]) throws -> [String] {
        guard !anchor.isEmpty, !entries.isEmpty else { candidate = nil; throw MuseFailure.thread }
        let length = min(12,anchor.count)
        guard entries.count >= length else { candidate = nil; throw MuseFailure.thread }
        let suffix = anchor.suffix(length)
        let ends = (length...entries.count).filter {
            MuseLayout.sameRun(suffix,entries[($0-length)..<$0])
        }
        // A repeated answer is not a duplicate delivery. Locate the old bubble
        // among equal texts using the persistent AX element when available.
        let end: Int
        if ends.count == 1 {
            end = ends[0]
        } else if let marker = anchor.last?.marker {
            let sameBubble = ends.filter { entries[$0-1].marker == marker }
            guard sameBubble.count == 1 else { candidate = nil; throw MuseFailure.thread }
            end = sameBubble[0]
        } else {
            candidate = nil
            throw MuseFailure.thread
        }
        let added = Array(entries.dropFirst(end))
        guard !added.isEmpty else {
            candidate = nil
            anchor = Array(entries.suffix(14))
            return []
        }
        guard candidate == added, candidate?.map(\.marker) == added.map(\.marker) else {
            candidate = added
            return []
        }
        candidate = nil
        anchor = Array(entries.suffix(14))
        return added.filter { !$0.isUser && !$0.text.isEmpty }.map(\.text)
    }
}

func chunks(_ text: String, limit: Int = 1700) -> [String] {
    var out = [String](), part = ""
    var units = 0
    for char in text {
        let n = String(char).utf16.count
        if units + n > limit && !part.isEmpty {
            out.append(part); part = ""; units = 0
        }
        part.append(char); units += n
    }
    if !part.isEmpty { out.append(part) }
    return out
}

struct Binding: Codable {
    let account: WXAccount
    var cursor = ""
    var context = ""
    var recent = [String]()
    mutating func accept(_ id: String) -> Bool {
        guard !id.isEmpty, !recent.contains(id) else { return false }
        recent.append(id)
        if recent.count > 64 { recent.removeFirst(recent.count-64) }
        return true
    }
}

enum Vault {
    private static let key: [String:Any] = [
        kSecClass as String:kSecClassGenericPassword,
        kSecAttrService as String:"app.musemacbridge.preview.wechat.v1",
        kSecAttrAccount as String:"private-binding"
    ]
    enum Failure: Error { case storage }
    static func load() throws -> Binding? {
        var query = key
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw Failure.storage }
        return try JSONDecoder().decode(Binding.self,from:data)
    }
    static func save(_ value: Binding) throws {
        let attrs = [kSecValueData as String:try JSONEncoder().encode(value)]
        var status = SecItemUpdate(key as CFDictionary,attrs as CFDictionary)
        if status == errSecItemNotFound {
            var query = key
            query[kSecValueData as String] = attrs[kSecValueData as String]
            query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            status = SecItemAdd(query as CFDictionary,nil)
        }
        guard status == errSecSuccess else { throw Failure.storage }
    }
    static func clear() throws {
        let status = SecItemDelete(key as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure.storage }
    }
}

/// A multipart reply is one queue entry. Its tail can never outlive it.
struct Delivery {
    private(set) var parts: ArraySlice<String>
    let reply: Bool
    init(_ text: String, reply: Bool) {
        self.reply = reply
        parts = chunks(text)[...]
    }
    mutating func acknowledge() { parts.removeFirst() }
}
