import AppKit
import SwiftUI
import Combine

@main @MainActor
enum BridgeApp {
    static func main() {
        if CommandLine.arguments.dropFirst().first == "--gateway" { Gateway.run(); return }
        let app = NSApplication.shared
        let owner = BridgeDelegate()
        app.delegate = owner
        app.setActivationPolicy(.regular)
        app.run()
        withExtendedLifetime(owner) {}
    }
}

@MainActor final class BridgeDelegate: NSObject, NSApplicationDelegate {
    private var window: NSWindow!
    private var item: NSStatusItem!
    private let controller = Controller()
    private var observer: AnyCancellable?
    private func entry(_ title: String, _ action: Selector, _ key: String = "") -> NSMenuItem {
        let row = NSMenuItem(title:title,action:action,keyEquivalent:key); row.target = self
        return row
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        if let bundle = Bundle.main.bundleIdentifier,
           let other = NSRunningApplication.runningApplications(withBundleIdentifier:bundle).first(where: {
               $0.processIdentifier != ProcessInfo.processInfo.processIdentifier && $0.isFinishedLaunching
           }) {
            other.activate(options:[]); NSApp.terminate(nil); return
        }
        let menu = NSMenu()
        let app = NSMenu()
        app.addItem(entry("显示主窗口",#selector(show)))
        app.addItem(entry("隐藏",#selector(hideApp),"h"))
        app.addItem(entry("退出 MuseMacBridge",#selector(quit),"q"))
        menu.addItem(NSMenuItem()); menu.items[0].submenu = app
        let edit = NSMenu(title:"编辑")
        for (name, action, key) in [("剪切","cut:","x"),("复制","copy:","c"),("粘贴","paste:","v"),("全选","selectAll:","a")] {
            edit.addItem(withTitle:name,action:NSSelectorFromString(action),keyEquivalent:key)
        }
        menu.addItem(NSMenuItem()); menu.items[1].submenu = edit
        NSApp.mainMenu = menu
        item = NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength)
        let popup = NSMenu()
        popup.addItem(entry("显示 MuseMacBridge",#selector(show)))
        let pause = entry("暂停同步",#selector(pauseLink))
        popup.addItem(pause); popup.addItem(.separator())
        popup.addItem(entry("退出",#selector(quit)))
        popup.autoenablesItems = false
        item.menu = popup
        observer = controller.$enabled.sink { [weak self] on in
            pause.isEnabled = on
            self?.item.button?.image = NSImage(systemSymbolName:on ? "bubble.left.and.bubble.right.fill" : "bubble.left.and.bubble.right",accessibilityDescription:"MuseMacBridge")
            self?.item.button?.toolTip = on ? "正在同步" : "未开启同步"
        }
        window = NSWindow(contentRect:NSRect(x:0,y:0,width:700,height:560), styleMask:[.titled,.closable,.miniaturizable],backing:.buffered,defer:false)
        window.title = "MuseMacBridge"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.backgroundColor = NSColor(srgbRed:0.973,green:0.98,blue:0.972,alpha:1)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView:BridgeView(c:controller))
        window.center()
        show()
    }
    @objc func pauseLink() { controller.pause("已暂停，未发送的内容不会补发。"); show() }
    @objc func quit() { controller.resetTasks(); NSApp.terminate(nil) }
    @objc func hideApp() { NSApp.hide(nil) }
    @objc func show() { NSApp.activate(ignoringOtherApps:true); window?.makeKeyAndOrderFront(nil) }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool) -> Bool { show();return true }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication) -> Bool { false }
}
