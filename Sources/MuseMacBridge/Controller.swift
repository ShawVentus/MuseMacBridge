import SwiftUI
import ServiceManagement
import CoreImage.CIFilterBuiltins

enum Screen { case welcome, demo, permission, login, ready, live }

protocol ChatWindow: Actor {
    func bindMain() async throws -> [MuseEntry]
    func snapshot(anchor: [MuseEntry]) async throws -> [MuseEntry]
    func submit(_ text:String, anchor:[MuseEntry]) async throws
}
extension MuseDesktop: ChatWindow {}

@MainActor final class Controller: ObservableObject {
    private let routeFile = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/MuseMacBridgeGateway/route")
    @Published var gatewayRoute: String?
    func refreshRoute() {
        guard !enabled, screen == .welcome else { return }
        let current = (try? String(contentsOf:routeFile,encoding:.utf8))?.trimmingCharacters(in:.whitespacesAndNewlines)
        gatewayRoute = (current == "legacy" || current == "relay") ? current : nil
    }
    func switchRoute(_ newMode:Bool) {
        refreshRoute()
        guard gatewayRoute != nil else { return }
        do {
            try (newMode ? "relay" : "legacy").write(to:routeFile,atomically:true,encoding:.utf8)
            refreshRoute()
            notice = "已更新选择。正在处理的消息可能仍由上一个版本完成。"
        } catch { notice = "切换失败，请在微信发送 /版本 核对。" }
    }

    @Published var screen: Screen = .welcome
    @Published var isolate = false
    @Published var consent = false
    @Published var notice = ""
    @Published var status = ""
    @Published var qr: NSImage?
    @Published var pin = ""
    @Published var askingPIN = false
    @Published var working = false
    @Published var enabled = false
    @Published var received = 0
    @Published var submitted = 0
    @Published var forwarded = 0
    @Published var confirmed = false
    @Published var autoStart = false
    @Published var hasBinding = false
    @Published var demoStep = 0
    @Published var runningMuse = false
    @Published var allowed = false
    private var account: Binding?
    private let wx: Weixin
    private let makeDesktop: () -> any ChatWindow
    private var desktop: any ChatWindow
    private let saveBinding: (Binding) throws -> Void
    private let interval: Duration

    init(client: Weixin = Weixin(), window: @escaping () -> any ChatWindow = { MuseDesktop() },
         save: @escaping (Binding) throws -> Void = Vault.save, interval: Duration = .seconds(4)) {
        wx = client
        makeDesktop = window
        desktop = window()
        saveBinding = save
        self.interval = interval
    }

    func useBinding(_ saved: Binding?) {
        account = saved
        hasBinding = saved != nil
        screen = hasBinding ? .ready : .login
    }

    private var operation: Task<Void,Never>?
    private var monitor: Task<Void,Never>?
    private var nonce = UUID()
    private var pinWait: CheckedContinuation<String,Error>?
    private var mirror = Mirror([])
    private var interacting = false
    private var started = Date()
    private var box = [Delivery]()
    private var retryAfterMessage = false
    private var delayed = false
    private var lastFailure = ""
    private var pendingUntil: ContinuousClock.Instant?

    func resetTasks() {
        nonce = UUID()
        operation?.cancel(); operation = nil
        monitor?.cancel(); monitor = nil
        pinWait?.resume(throwing: CancellationError()); pinWait = nil
        pin = ""; askingPIN = false; qr = nil
        desktop = makeDesktop()
        enabled = false; working = false; interacting = false
        mirror = Mirror([]); box.removeAll(); retryAfterMessage = false
        status = ""; notice = ""; lastFailure = ""; delayed = false
    }
    func home() {
        resetTasks()
        screen = .welcome; consent = false; isolate = false
        account = nil; demoStep = 0
    }
    func demo() {
        resetTasks(); screen = .demo; demoStep = 0
    }
    func play() {
        guard demoStep == 0 else { return }
        demoStep = 1
        operation = Task {
            for step in 2...4 {
                try? await Task.sleep(for:.milliseconds(670))
                guard !Task.isCancelled else { return }
                demoStep = step
            }
        }
    }
    func setup() {
        resetTasks(); screen = .permission
        refresh()
    }
    func refresh() {
        allowed = MuseDesktop.trusted
        runningMuse = MuseDesktop.running
        autoStart = SMAppService.mainApp.status == .enabled
    }
    func permission() {
        MuseDesktop.requestAccess()
        NSWorkspace.shared.open(URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
    func loginItem(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            refresh()
            if on && !autoStart { notice = "请在系统设置的登录项中允许本应用。" }
        } catch { notice = "设置未生效。请先把应用移到「应用程序」，再检查系统登录项。" }
    }
    func checkWindow() {
        guard !working && isolate else { return }
        refresh()
        guard allowed && runningMuse else { notice = "请打开 Muse 并授予辅助功能权限。"; return }
        let id = nonce
        working = true; notice = ""; status = "正在定位 Main Chat…"
        operation = Task {
            defer { if nonce == id { working = false } }
            do {
                let entries = try await desktop.bindMain()
                guard id == nonce else { return }
                guard !entries.isEmpty else { throw MuseFailure.thread }
                try useBinding(Vault.load())
                status = ""
            } catch { if nonce == id { status = ""; notice = explain(error) } }
        }
    }
    func scan() {
        guard isolate && !working && screen == .login else { return }
        working = true; notice = ""; status = "正在获取微信二维码…"
        let id = nonce
        operation = Task {
            defer { if nonce == id { working = false; qr = nil; askingPIN = false; pin = "" } }
            do {
                let value = try await wx.login(qr: { [weak self] url in
                    Task { @MainActor in
                        guard let self, self.nonce == id, self.screen == .login, self.working else { return }
                        self.qr = Self.image(url)
                        self.status = self.qr == nil ? "二维码无法显示，请取消后重试。" : "请用微信扫码，在手机上确认"
                    }
                }, verify: { [weak self] in
                    guard let self else { throw CancellationError() }
                    return try await self.awaitPIN(id)
                })
                guard id == nonce else { return }
                let binding = Binding(account:value)
                try saveBinding(binding)
                useBinding(binding); status = ""
            } catch {
                if nonce == id {
                    status = ""
                    notice = error is Vault.Failure ? explain(error) : "未完成绑定。请检查网络、微信机器人资格或二维码有效期，再重试。"
                }
            }
        }
    }
    private func awaitPIN(_ id: UUID) async throws -> String {
        guard id == nonce, !Task.isCancelled else { throw CancellationError() }
        askingPIN = true; pin = ""; status = "请填写手机上显示的验证码"
        return try await withCheckedThrowingContinuation { pinWait = $0 }
    }
    func verify() {
        guard !pin.isEmpty, pin.count <= 12, pin.allSatisfy({ $0.isNumber }) else { return }
        pinWait?.resume(returning:pin); pinWait = nil; pin = ""; askingPIN = false
        status = "正在等待确认…"
    }
    private static func image(_ value:String) -> NSImage? {
        let gen = CIFilter.qrCodeGenerator()
        gen.message = Data(value.utf8); gen.correctionLevel = "M"
        guard let ci = gen.outputImage?.transformed(by:.init(scaleX:8,y:8)),
              let cg = CIContext().createCGImage(ci,from:ci.extent) else { return nil }
        return NSImage(cgImage:cg,size:ci.extent.size)
    }
    func unbind() {
        resetTasks()
        do {
            try Vault.clear(); hasBinding = false; account = nil
            home()
            if SMAppService.mainApp.status == .enabled { loginItem(false) }
            notice = notice.isEmpty ? "已清除本机连接。若要撤销微信端授权，请在微信中移除机器人。" : "已清除本机凭据，请在系统设置中手动检查登录项。"
        } catch { home(); notice = "钥匙串清理失败，请检查权限后重试。" }
    }
    func pause(_ message:String = "") {
        resetTasks(); screen = .ready; consent = false; notice = message
    }
    func connect() {
        guard consent && isolate && !working && account != nil else { return }
        resetTasks()
        let id = nonce
        working = true; status = "正在确认主聊天…"
        operation = Task {
            do {
                let baseline = try await desktop.bindMain()
                guard nonce == id else { return }
                guard !baseline.isEmpty else { throw MuseFailure.thread }
                mirror = Mirror(baseline)
                started = Date(); pendingUntil = nil
                received = 0; submitted = 0; forwarded = 0; confirmed = false
                status = "已开启，请从微信发送第一条文字"
                screen = .live; working = false; enabled = true
                monitor = Task { await self.watch(id) }
                await listen(id)
            } catch { if nonce == id { pause(explain(error)) } }
        }
    }
    private func listen(_ id:UUID) async {
        var delay = 2
        while nonce == id, !Task.isCancelled, let a = account {
            do {
                let batch = try await wx.poll(a.account,cursor:a.cursor)
                guard nonce == id else { return }
                if delayed { notice = lastFailure; delayed = false }
                delay = 2
                var next = a
                next.cursor = batch.cursor.isEmpty ? a.cursor : batch.cursor
                var inbox = [WXMessage]()
                for m in batch.messages where next.accept(m.id) {
                    guard let sent = m.sentAt, sent >= started else {
                        if m.sentAt == nil { notice = "已跳过时间不明的消息，请重新发送。" }
                        continue
                    }
                    next.context = m.context; inbox.append(m)
                }
                if a.cursor != next.cursor || a.recent != next.recent {
                    do { try saveBinding(next) } catch { pause(explain(error)); return }
                    account = next
                }
                for m in inbox {
                    guard nonce == id else { return }
                    retryAfterMessage = false; received += 1; status = "微信已收到，正在交给 Muse"
                    guard let text = m.text, !text.isEmpty else {
                        box.append(Delivery("当前只支持文字，请发一条文字消息。",reply:false)); continue
                    }
                    // Let the watcher advance past our previous submission before typing again.
                    while let until = pendingUntil, ContinuousClock.now < until {
                        try await Task.sleep(for:.seconds(1))
                        guard nonce == id else { return }
                    }
                    guard pendingUntil == nil else {
                        pendingUntil = nil
                        box.append(Delivery("上一条消息仍在处理，本条没有提交，请稍后重发。",reply:false))
                        continue
                    }
                    interacting = true
                    do {
                        try await desktop.submit(text,anchor:mirror.anchor)
                        guard nonce == id else { return }
                        pendingUntil = .now + .seconds(30); submitted += 1; status = "已提交至 Muse，正在监听新回复"
                        if !retryAfterMessage { notice = ""; lastFailure = "" }
                    } catch {
                        guard nonce == id else { return }
                        let message = explain(error)
                        notice = message; lastFailure = message
                        box.append(Delivery("桥接提示 · " + message,reply:false))
                        status = "请检查 Muse 窗口"
                    }
                    interacting = false
                }
                if batch.messages.isEmpty { try await Task.sleep(for:.milliseconds(550)) }
            } catch {
                guard nonce == id else { return }
                if case WXError.expired = error { pause("微信绑定已失效，请解除绑定后重新扫码。"); return }
                delayed = true
                notice = "微信暂时无法连接，稍后自动重试。"
                try? await Task.sleep(for:.seconds(delay)); delay = min(45,delay*2)
            }
        }
    }
    private func watch(_ id: UUID) async {
        var misses = 0
        while nonce == id && !Task.isCancelled {
            try? await Task.sleep(for:interval)
            guard nonce == id else { return }
            if interacting { continue }
            do {
                let snapshot = try await desktop.snapshot(anchor:mirror.anchor)
                guard nonce == id else { return }
                if interacting { continue }
                let incoming = try mirror.observe(snapshot)
                if !incoming.isEmpty { pendingUntil = nil }
                for reply in incoming { box.append(Delivery(reply,reply:true)) }
                if box.reduce(0, { $0 + $1.parts.count }) > 80 { pause("待发送内容过多，已暂停。请在 Muse 查看原消息。"); return }
                if misses > 0 { notice = lastFailure }; misses = 0
            } catch {
                guard nonce == id else { return }
                misses += 1; notice = explain(error)
                if misses >= 6 { pause("无法持续确认主聊天，已暂停。请打开 Main Chat 后重新开启。"); return }
                continue
            }
            while nonce == id && !interacting && !retryAfterMessage,
                  let a = account, let part = box.first?.parts.first {
                guard !a.context.isEmpty else { status = "有新回复，请先从微信发一条文字"; break }
                do {
                    try await wx.send(part,to:a.account,context:a.context)
                    guard nonce == id else { return }
                    box[0].acknowledge()
                    if box[0].parts.isEmpty {
                        let completed = box.removeFirst()
                        if completed.reply {
                            forwarded += 1
                            status = "微信接口已接受，等你确认手机收件"
                        }
                    }
                } catch {
                    guard nonce == id else { return }
                    if case WXError.expired = error { pause("微信绑定已失效，请解除绑定后重新扫码。"); return }
                    if case WXError.rejected = error {
                        // A newer conversation may already have arrived during the request.
                        retryAfterMessage = account?.context == a.context
                        lastFailure = "微信拒收，请发一条文字刷新会话后重试。"
                    } else {
                        box.removeFirst()
                        lastFailure = "发送结果不明，已停止发送这条消息的剩余部分。请在 Muse 查看完整内容。"
                    }
                    notice = lastFailure; break
                }
            }
        }
    }
    private func explain(_ e:Error) -> String {
        if e is Vault.Failure { return "无法访问钥匙串。请先允许本应用使用自己的凭据。" }
        guard let e = e as? MuseFailure else { return "检查未完成，请重新打开 Muse 后重试。" }
        switch e {
        case .permission: return "请为此应用开启辅助功能，再回来检查。"
        case .window: return "请打开已登录的 Muse 主窗口。"
        case .thread: return "请打开 Main Chat，确保有可见的历史消息，必要时重新开启同步。"
        case .draft: return "Muse 中有草稿，已保留。处理草稿后请重发。"
        case .busy: return "Muse 正忙，请稍后再发。"
        case .focus: return "窗口焦点发生变化，请检查 Muse 输入框。"
        case .verify: return "无法核对输入，已停止发送。请查看 Muse 草稿。"
        case .tooLong: return "请发送较短的单行文字。"
        case .uncertain: return "无法确认是否已发送，请在 Muse 查看，避免重复提交。"
        }
    }
}
