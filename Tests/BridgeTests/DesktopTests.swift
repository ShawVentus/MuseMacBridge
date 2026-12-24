import Foundation
import Testing
@testable import MuseMacBridge

final class DesktopTests {
    private let base = [
        MuseRow([0], "AXButton", title: "Main chat"),
        MuseRow([1], "AXGroup", title: "Chat thread")
    ]
    private let user = MuseEntry(isUser: true, text: "一\n二")
    private let reply = MuseEntry(isUser: false, text: "三\n四")

    @Test func testScopedMessagesInTraversalOrder() throws {
        let rows = base + [
            MuseRow([1,0,1,0], "AXStaticText", value: "You:"),
            MuseRow([1,0,1,1], "AXStaticText", value: "一"),
            MuseRow([1,0,1,2,0], "AXStaticText", value: "二"),
            MuseRow([1,0,10,0], "AXStaticText", value: " 三"),
            MuseRow([1,0,10,1], "AXStaticText", value: "四 "),
            MuseRow([1,0,10,2,0], "AXPopUpButton", title: "React"),
            MuseRow([1,0,11,0], "AXStaticText", value: "生成中"),
            MuseRow([1,1,0,0], "AXStaticText", value: "其他区域"),
            MuseRow([1,1,0,1,0], "AXPopUpButton", title: "React")
        ]
        checkEqual(try MuseLayout.entries(rows), [user, reply])
    }

    @Test func testAssistantOnly() throws {
        let rows = base + [
            MuseRow([1,0,0,0], "AXStaticText", value: "欢迎"),
            MuseRow([1,0,0,1,0], "AXPopUpButton", title: "React")
        ]
        checkEqual(try MuseLayout.entries(rows), [MuseEntry(isUser: false, text: "欢迎")])
    }

    @Test func testUnsafeLayoutRejected() {
        checkError(try MuseLayout.entries([base[1]]))
        checkError(try MuseLayout.entries(base + [base[0]]))
        checkError(try MuseLayout.entries(base + [base[1]]))
        checkError(try MuseLayout.entries(base + Array(repeating: MuseRow([], "AXGroup"), count: 1598)))
        checkError(try MuseLayout.entries(base + [MuseRow([1,0,0,0], "AXPopUpButton", title: "React")]))
    }

    @Test func testSnapshotCanAdvanceButSendRequiresExactTail() {
        let old = [user, reply]
        let more = old + [user]
        checkTrue(MuseLayout.continues(old, more))
        checkFalse(MuseLayout.continues(old, [reply, user]))
        checkFalse(MuseLayout.matches(old, more))
        checkTrue(MuseLayout.matches(old, [reply] + old))
        checkFalse(MuseLayout.matches([], []))
        checkFalse(MuseLayout.continues([], old))
        checkFalse(MuseLayout.matches(old, [reply]))
    }

    @Test func testPostNeedsNewUserInExpectedPosition() {
        let old = [reply]
        checkTrue(MuseLayout.confirmed(user.text, after: old, in: old + [user]))
        checkTrue(MuseLayout.confirmed(user.text, after: [user, reply],
                                           in: [user, reply, user, MuseEntry(isUser: false, text: "好")]))
        checkFalse(MuseLayout.confirmed(user.text, after: [user], in: [user]))
        checkFalse(MuseLayout.confirmed(user.text, after: old, in: [user, reply]))
        checkFalse(MuseLayout.confirmed("其他", after: old, in: old + [user]))
    }

    @Test func testDraftAndTextInStaticChildren() throws {
        try MuseLayout.verifyInput(value: "", fragments: [], expected: "")
        try MuseLayout.verifyInput(value: nil, fragments: ["Message"], expected: "", placeholder: "Message")
        checkError(try MuseLayout.verifyInput(value: "Message", fragments: [], expected: "", placeholder: "Message"))
        try MuseLayout.verifyInput(value: "", fragments: ["甲", "乙"], expected: "甲乙")
        try MuseLayout.verifyInput(value: nil, fragments: ["甲"], expected: "甲")
        checkError(try MuseLayout.verifyInput(value: "", fragments: ["既有草稿"], expected: "")) {
            checkEqual($0 as? MuseFailure, .draft)
        }
        checkError(try MuseLayout.verifyInput(value: nil, fragments: [], expected: ""))
        checkError(try MuseLayout.verifyInput(value: "甲", fragments: [], expected: "乙"))
    }

    @Test func testChunkingPreservesGraphemesAndRejectsUnsafeInput() throws {
        let text = String(repeating: "甲", count: 17) + "👨‍👩‍👧‍👧e\u{301}"
        let parts = try MuseLayout.chunks(text)
        checkEqual(parts.count, 2)
        checkTrue(parts.allSatisfy { $0.utf16.count <= 18 })
        checkTrue(parts.joined().utf16.elementsEqual(text.utf16))
        for invalid in ["", " ", "a\nb", "a\rb", "a\tb", "a\u{2028}b", String(repeating: "a", count: 4097)] {
            checkError(try MuseLayout.chunks(invalid))
        }
    }
}
