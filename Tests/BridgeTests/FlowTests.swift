import Foundation
import Testing
@testable import MuseMacBridge

final class FlowTests {
    @Test func testMirror() throws {
        let a = MuseEntry(isUser:true,text:"消息")
        let b = MuseEntry(isUser:false,text:"相同回复")
        let z = MuseEntry(isUser:false,text:"开场")
        var c = Mirror([z,a,b])
        checkEqual(try c.observe([z,a,b]), [])
        checkEqual(try c.observe([z,a,b,a,b]), [])
        checkEqual(try c.observe([z,a,b,a,b]), [b.text])
        checkEqual(try c.observe([z,a,b,a,b]), [])
        checkError(try c.observe([a,a]))
    }
    @Test func testNoHistoryReplay() throws {
        let a = MuseEntry(isUser:true,text:"重复")
        let b = MuseEntry(isUser:false,text:"答复")
        var c = Mirror([a,b])
        let old = [a,b,MuseEntry(isUser:false,text:"旧答复"),a,b]
        checkError(try c.observe(old))
        checkError(try c.observe(old))
    }
    @Test func testStreaming() throws {
        let a = MuseEntry(isUser:true,text:"一")
        let b = MuseEntry(isUser:false,text:"二")
        let c = MuseEntry(isUser:false,text:"二三")
        var m = Mirror([a])
        checkEqual(try m.observe([a,b]),[])
        checkEqual(try m.observe([a,c]),[])
        checkEqual(try m.observe([a,c]),["二三"])
    }
    @Test func testEmoji() {
        let text = "桥🌁👩‍💻" + String(repeating:"你好",count:2500)
        checkEqual(chunks(text).joined(),text)
        checkEqual(chunks("ab🌁c",limit:3),["ab","🌁c"])
    }
}
