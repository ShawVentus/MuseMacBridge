import AppKit
import ApplicationServices
import Foundation

struct MuseEntry: Sendable, Equatable {
    let isUser: Bool
    let text: String
    // Local only. A re-render can change the AX element without changing the message.
    var marker: UUID? = nil
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.isUser == rhs.isUser && lhs.text == rhs.text
    }
}

enum MuseFailure: Error {
    case permission, window, thread, draft, busy, focus, verify, tooLong, uncertain
}

// Paths use child indices, so sibling 10 can never be mistaken for sibling 1.
struct MuseRow {
    let path: [Int]
    let role: String
    let title: String
    let value: String
    var marker: UUID?

    init(_ path: [Int], _ role: String, title: String = "", value: String = "") {
        self.path = path
        self.role = role
        self.title = title
        self.value = value
    }
}

enum MuseLayout {
    static func entries(_ rows: [MuseRow]) throws -> [MuseEntry] {
        let threads = rows.filter { $0.role == "AXGroup" && $0.title == "Chat thread" }
        guard rows.count < 1600, threads.count == 1,
              rows.filter({ $0.role == "AXButton" && $0.title == "Main chat" }).count == 1
        else { throw MuseFailure.thread }

        let prefix = threads[0].path + [0]
        let list = rows.filter { $0.path.count > prefix.count && $0.path.starts(with: prefix) }
        var result = [MuseEntry]()
        for (i, row) in list.enumerated() {
            if row.role == "AXStaticText", row.value == "You:" {
                let parent = row.path.dropLast()
                guard parent.count > prefix.count else { throw MuseFailure.thread }
                let text = list.dropFirst(i + 1).prefix { $0.path.starts(with: parent) }
                    .filter { $0.role == "AXStaticText" }.map(\.value).joined(separator: "\n")
                if !text.isEmpty { result.append(MuseEntry(isUser: true, text: text, marker: row.marker)) }
            }
            if row.role == "AXPopUpButton", row.title == "React" {
                let parent = row.path.dropLast(2)
                guard parent.count > prefix.count else { throw MuseFailure.thread }
                let text = list.prefix(i).filter {
                    $0.path.starts(with: parent) && $0.role == "AXStaticText" && !$0.value.isEmpty
                }.map(\.value).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { result.append(MuseEntry(isUser: false, text: text, marker: row.marker)) }
            }
        }
        return result
    }

    // If the app shows another conversation with the same opening words,
    // text alone is insufficient. Require a surviving UI marker in that run.
    static func sameRun(_ history: ArraySlice<MuseEntry>, _ view: ArraySlice<MuseEntry>) -> Bool {
        guard !history.isEmpty, history.elementsEqual(view) else { return false }
        guard history.contains(where: { $0.marker != nil }) else { return true }
        return zip(history,view).contains { old, new in old.marker != nil && old.marker == new.marker }
    }

    static func matches(_ anchor: [MuseEntry], _ entries: [MuseEntry]) -> Bool {
        let recent = anchor.suffix(12)
        return sameRun(recent,entries.suffix(recent.count))
    }

    static func continues(_ recent: [MuseEntry], _ entries: [MuseEntry]) -> Bool {
        guard !recent.isEmpty, entries.count >= recent.count else { return false }
        return (recent.count...entries.count).contains { end in
            sameRun(recent[...],entries[(end - recent.count)..<end])
        }
    }

    static func confirmed(_ text: String, after anchor: [MuseEntry], in entries: [MuseEntry]) -> Bool {
        guard let index = entries.lastIndex(where: { $0.isUser }),
              entries[index].text.utf16.elementsEqual(text.utf16),
              (entries.count > anchor.count || !matches(anchor, entries)) else { return false }
        return matches(anchor, Array(entries.prefix(index)))
    }

    static func verifyInput(value: String?, fragments: [String], expected: String, placeholder: String? = nil) throws {
        if expected.isEmpty, value?.isEmpty != false, let placeholder, !placeholder.isEmpty, fragments == [placeholder] { return }
        let fallback = fragments.joined()
        let actual = value.flatMap { $0.isEmpty ? nil : $0 } ?? fallback
        guard value != nil || !fallback.isEmpty else { throw MuseFailure.verify }
        guard actual.utf16.elementsEqual(expected.utf16) else {
            throw expected.isEmpty ? MuseFailure.draft : MuseFailure.verify
        }
    }

    static func chunks(_ text: String) throws -> [String] {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !text.unicodeScalars.contains(where: { $0.properties.generalCategory == .control ||
                  CharacterSet.newlines.contains($0) }) else { throw MuseFailure.verify }
        guard text.count <= 4096 else { throw MuseFailure.tooLong }
        var chunks = [String]()
        var part = ""
        for character in text {
            let next = String(character)
            guard next.utf16.count <= 18 else { throw MuseFailure.tooLong }
            if part.utf16.count + next.utf16.count > 18 {
                chunks.append(part)
                part = ""
            }
            part += next
        }
        if !part.isEmpty { chunks.append(part) }
        return chunks
    }
}

private func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
    var result: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, key as CFString, &result) == .success else { return nil }
    return result
}

private func isSendButton(_ element: AXUIElement) -> Bool {
    ["AXTitle", "AXDescription", "AXHelp"].contains { attribute(element, $0) as? String == "Send" }
}

private struct MuseWindow {
    let app: NSRunningApplication
    let root: AXUIElement
    let window: AXUIElement
    let main: AXUIElement
    let input: AXUIElement
    let sendButtons: [AXUIElement]
    let rows: [MuseRow]

    func checkInput(_ expected: String) throws {
        guard attribute(input, "AXRole") as? String == "AXTextArea",
              attribute(input, "AXTitle") as? String == "Message" else { throw MuseFailure.verify }
        let value = attribute(input, "AXValue") as? String
        var fragments = [String]()
        var count = 0
        func readChildren(_ element: AXUIElement, depth: Int) throws {
            var raw: CFTypeRef?
            let status = AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &raw)
            if status == .noValue || status == .attributeUnsupported { return }
            guard status == .success, let children = raw as? [AXUIElement] else { throw MuseFailure.verify }
            for child in children {
                count += 1
                var pid: pid_t = 0
                guard depth < 16, count <= 256, AXUIElementGetPid(child, &pid) == .success,
                      pid == app.processIdentifier, let role = attribute(child, "AXRole") as? String
                else { throw MuseFailure.verify }
                if role == "AXStaticText" {
                    guard let part = attribute(child, "AXValue") as? String else { throw MuseFailure.verify }
                    fragments.append(part)
                } else {
                    try readChildren(child, depth: depth + 1)
                }
            }
        }
        if value?.isEmpty != false { try readChildren(input, depth: 0) }
        try MuseLayout.verifyInput(value: value, fragments: fragments, expected: expected, placeholder: attribute(input, "AXPlaceholderValue") as? String)
        guard attribute(input, "AXEnabled") as? Bool != false,
              !rows.contains(where: { $0.role == "AXButton" &&
                  ["Stop", "Stop generating", "Stop responding"].contains($0.title) })
        else { throw MuseFailure.busy }
    }

    func checkFocus() throws {
        guard !app.isTerminated, app.isActive,
              let focused = attribute(root, "AXFocusedUIElement"), CFEqual(focused, input),
              let focusedWindow = attribute(root, "AXFocusedWindow"), CFEqual(focusedWindow, window)
        else { throw MuseFailure.focus }
    }

    func key(_ code: CGKeyCode, text: String = "") throws {
        guard let down = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: false)
        else { throw MuseFailure.verify }
        let units = Array(text.utf16)
        for event in [down, up] {
            event.flags = []
            if !units.isEmpty {
                event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
            }
        }
        try Task.checkCancellation()
        try checkFocus()
        down.postToPid(app.processIdentifier)
        up.postToPid(app.processIdentifier)
    }
}

actor MuseDesktop {
    private static let bundle = "com.meta.endo"
    nonisolated static var trusted: Bool { AXIsProcessTrusted() }
    nonisolated static var running: Bool {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundle).contains { !$0.isTerminated }
    }
    nonisolated static func requestAccess() {
        let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
    }

    private var bound: AXUIElement?
    private var working = false
    // Retain only message markers, scoped to the current Muse window.
    private var markers: [(AXUIElement, UUID)] = []

    private func inspect(binding: Bool = false, locateSend: Bool = false) throws -> MuseWindow {
        guard Self.trusted else { throw MuseFailure.permission }
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundle)
            .filter { !$0.isTerminated }
        guard apps.count == 1 else { throw MuseFailure.window }
        let app = apps[0]
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 1)
        guard let windows = attribute(root, "AXWindows") as? [AXUIElement] else { throw MuseFailure.window }
        let keys = ["AXRole", "AXTitle", "AXChildren"] as CFArray
        var candidates = [MuseWindow]()
        var nextMarkers: [(AXUIElement, UUID)] = []
        for window in windows {
            if !binding {
                guard let bound else { throw MuseFailure.thread }
                if !CFEqual(bound, window) { continue }
            }
            var rows = [MuseRow]()
            var buttons = [AXUIElement]()
            var inputs = [AXUIElement]()
            var sends = [AXUIElement]()
            func walk(_ element: AXUIElement, path: [Int]) throws {
                try Task.checkCancellation()
                var owner: pid_t = 0
                guard AXUIElementGetPid(element, &owner) == .success, owner == app.processIdentifier,
                      rows.count < 1599, path.count <= 36 else { throw MuseFailure.thread }
                var values: CFArray?
                guard AXUIElementCopyMultipleAttributeValues(element, keys, [], &values) == .success,
                      let parts = values as? [Any], parts.count == 3 else { throw MuseFailure.window }
                let role = parts[0] as? String ?? ""
                let title = parts[1] as? String ?? ""
                if role == "AXButton", title == "Main chat" { buttons.append(element) }
                if locateSend, role == "AXButton", isSendButton(element) { sends.append(element) }
                if role == "AXTextArea", title == "Message" { inputs.append(element) }
                let value = role == "AXStaticText" ? attribute(element, "AXValue") as? String : nil
                var row = MuseRow(path, role, title: title, value: value ?? "")
                if (role == "AXStaticText" && value == "You:") ||
                    (role == "AXPopUpButton" && title == "React") {
                    let marker = markers.first(where: { CFEqual($0.0, element) })?.1 ?? UUID()
                    row.marker = marker
                    nextMarkers.append((element, marker))
                }
                rows.append(row)
                if let children = parts[2] as? [AXUIElement] {
                    for (index, child) in children.enumerated() { try walk(child, path: path + [index]) }
                }
            }
            try walk(window, path: [])
            guard !buttons.isEmpty else { continue }
            guard buttons.count == 1, inputs.count == 1 else { throw MuseFailure.thread }
            candidates.append(MuseWindow(app: app, root: root, window: window,
                                         main: buttons[0], input: inputs[0], sendButtons: sends, rows: rows))
        }
        guard candidates.count == 1 else { throw MuseFailure.window }
        markers = nextMarkers
        return candidates[0]
    }

    func bindMain() async throws -> [MuseEntry] {
        guard !working else { throw MuseFailure.busy }
        working = true
        defer { working = false }
        bound = nil
        markers.removeAll()
        let initial = try inspect(binding: true)
        try initial.checkInput("")
        try Task.checkCancellation()
        guard AXUIElementPerformAction(initial.main, kAXPressAction as CFString) == .success
        else { throw MuseFailure.thread }
        var previous: [MuseEntry]?
        for _ in 0..<6 {
            try await Task.sleep(for: .milliseconds(350))
            let state = try inspect(binding: true)
            guard CFEqual(initial.window, state.window) else { throw MuseFailure.window }
            try state.checkInput("")
            let messages = try MuseLayout.entries(state.rows)
            if !messages.isEmpty, previous == messages {
                bound = state.window
                return messages
            }
            previous = messages
        }
        throw MuseFailure.thread
    }

    private func checkedState(_ anchor: [MuseEntry], locateSend: Bool = false) throws -> (MuseWindow, [MuseEntry]) {
        let state = try inspect(locateSend: locateSend)
        let entries = try MuseLayout.entries(state.rows)
        guard MuseLayout.continues(Array(anchor.suffix(12)), entries) else { throw MuseFailure.thread }
        return (state, entries)
    }

    func snapshot(anchor: [MuseEntry]) async throws -> [MuseEntry] {
        guard !working else { throw MuseFailure.busy }
        let (_, entries) = try checkedState(anchor)
        return entries
    }

    func submit(_ text: String, anchor: [MuseEntry]) async throws {
        guard !working else { throw MuseFailure.busy }
        working = true
        defer { working = false }
        let chunks = try MuseLayout.chunks(text)
        let (state, current) = try checkedState(anchor)
        guard MuseLayout.matches(anchor, current) else { throw MuseFailure.thread }
        try state.checkInput("")
        try Task.checkCancellation()
        if state.app.isHidden { _ = state.app.unhide() }
        if attribute(state.window, "AXMinimized") as? Bool == true {
            guard AXUIElementSetAttributeValue(state.window, kAXMinimizedAttribute as CFString,
                                               kCFBooleanFalse) == .success else { throw MuseFailure.window }
        }
        _ = state.app.activate(options: [])
        try await Task.sleep(for: .milliseconds(180))
        guard state.app.isActive,
              AXUIElementSetAttributeValue(state.input, kAXFocusedAttribute as CFString,
                                           kCFBooleanTrue) == .success else { throw MuseFailure.focus }
        try await Task.sleep(for: .milliseconds(100))

        func validate(_ expected: String) throws -> MuseWindow {
            let (now, messages) = try checkedState(anchor, locateSend: !expected.isEmpty)
            guard CFEqual(now.input, state.input), MuseLayout.matches(anchor, messages)
            else { throw MuseFailure.thread }
            try now.checkInput(expected)
            try now.checkFocus()
            return now
        }
        _ = try validate("")
        var typed = ""
        for chunk in chunks {
            try state.checkInput(typed)
            try state.key(0, text: chunk)
            typed += chunk
            try await Task.sleep(for: .milliseconds(30))
        }
        try await Task.sleep(for: .milliseconds(400))
        let ready = try validate(text)
        guard ready.sendButtons.count == 1, let button = ready.sendButtons.first,
              attribute(button, "AXRole") as? String == "AXButton", isSendButton(button),
              attribute(button, "AXEnabled") as? Bool != false else { throw MuseFailure.verify }
        try ready.checkInput(text)
        try ready.checkFocus()
        try Task.checkCancellation()
        // A timeout may occur even after a successful press. Never auto-retry.
        guard AXUIElementPerformAction(button, kAXPressAction as CFString) == .success
        else { throw MuseFailure.uncertain }
        do {
            for _ in 0..<8 {
                try await Task.sleep(for: .milliseconds(250))
                let (_, messages) = try checkedState(anchor)
                if MuseLayout.confirmed(text, after: anchor, in: messages) {
                    return
                }
            }
        } catch { throw MuseFailure.uncertain }
        throw MuseFailure.uncertain
    }
}
