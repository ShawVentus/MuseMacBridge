import SwiftUI

private let ink = Color(red:0.08,green:0.18,blue:0.19)
private let teal = Color(red:0.015,green:0.39,blue:0.34)
private let mint = Color(red:0.87,green:0.95,blue:0.91)
private let muted = Color(red:0.31,green:0.39,blue:0.40)
private let paper = Color(red:0.973,green:0.98,blue:0.972)

struct ActionStyle: ButtonStyle {
    var primary = true
    @Environment(\.isEnabled) var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size:14,weight:.semibold))
            .padding(.horizontal,18).frame(height:40)
            .foregroundStyle(primary ? .white : ink)
            .background(RoundedRectangle(cornerRadius:11).fill(primary ? teal : .white))
            .overlay(RoundedRectangle(cornerRadius:11).stroke(primary ? Color.clear : ink.opacity(0.17)))
            .opacity(enabled ? (configuration.isPressed ? 0.65 : 1) : 0.38)
            .contentShape(Rectangle())
    }
}

struct BridgeView: View {
    @ObservedObject var c: Controller
    @State private var forget = false
    @State private var stop = false
    @State private var extra = false
    @Environment(\.accessibilityReduceMotion) var reduce
    private var badge: String {
        switch c.screen {
        case .welcome: return c.gatewayRoute == nil ? "未连接" : "共用微信入口"
        case .demo: return "离线演示"
        case .permission: return "1 / 3   检查环境"
        case .login: return "2 / 3   绑定微信"
        case .ready: return "3 / 3   待开启"
        case .live: return "正在同步"
        }
    }
    var body: some View {
        VStack(alignment:.leading,spacing:0) {
            HStack(spacing:10) {
                Image(nsImage:NSApplication.shared.applicationIconImage).resizable().frame(width:36,height:36)
                Text("MuseMacBridge").font(.system(size:17,weight:.bold,design:.rounded))
                Text("试用版").font(.system(size:11,weight:.medium)).foregroundStyle(muted)
                Spacer()
                HStack(spacing:7) {
                    Circle().foregroundStyle(c.enabled ? teal : muted).frame(width:7,height:7)
                    Text(badge).font(.system(size:12,weight:.medium))
                }.padding(.horizontal,12).padding(.vertical,7).background(c.enabled ? mint : ink.opacity(0.055),in:Capsule())
                Button { extra = true } label: { Image(systemName:"questionmark.circle").font(.system(size:18)) }
                    .buttonStyle(.plain).help("使用说明与隐私").accessibilityLabel("使用说明与隐私")
                    .popover(isPresented:$extra) { help }
            }.padding(.top,12).padding(.bottom,19)
            Divider()
            VStack(alignment:.leading,spacing:15) {
                switch c.screen {
                case .welcome: if let route = c.gatewayRoute { gateway(route) } else { welcome }
                case .demo: demo
                case .permission: permission
                case .login: login
                case .ready: ready
                case .live: live
                }
                Spacer(minLength:0)
            }.padding(.top,24).frame(maxWidth:.infinity,alignment:.leading)
            if !c.notice.isEmpty {
                Label(c.notice,systemImage:"info.circle.fill").font(.system(size:13,weight:.medium))
                    .foregroundStyle(Color(red:0.50,green:0.26,blue:0.055)).lineLimit(3).fixedSize(horizontal:false,vertical:true).padding(.bottom,10)
            }
            Divider()
            HStack(spacing:10) { controls }.padding(.vertical,19)
        }.padding(.horizontal,32).frame(width:700,height:560)
        .foregroundStyle(ink).background(paper).tint(teal).preferredColorScheme(.light)
        .animation(reduce ? nil : .easeInOut(duration:0.17),value:c.screen)
        .onAppear { c.refreshRoute() }
        .onReceive(Timer.publish(every:3,on:.main,in:.common).autoconnect()) { _ in
            if c.screen == .welcome && c.gatewayRoute != nil { c.refreshRoute() }
        }
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) { _ in
            if c.screen == .permission { c.refresh() } else { c.refreshRoute() }
        }
        .alert("清除这台 Mac 上的连接？",isPresented:$forget) {
            Button("取消",role:.cancel) {}
            Button("解除绑定",role:.destructive) { c.unbind() }
        } message: { Text("清除本应用的钥匙串记录和登录启动项。不会删除微信或 Muse 里的聊天。") }
        .alert("暂停同步？",isPresented:$stop) {
            Button("取消",role:.cancel) {}
            Button("暂停") { c.pause() }
        } message: { Text("已发出的消息无法撤回。未发出的内容不会保留，继续时从最新位置开始。") }
    }

    func title(_ text:String,_ detail:String) -> some View {
        VStack(alignment:.leading,spacing:7) {
            Text(text).font(.system(size:27,weight:.bold))
            Text(detail).font(.system(size:14)).foregroundStyle(muted).lineSpacing(3).fixedSize(horizontal:false,vertical:true)
        }
    }
    func row(_ symbol:String,_ name:String,_ sub:String,_ ok:Bool = false) -> some View {
        HStack(spacing:14) {
            Image(systemName:ok ? "checkmark.circle.fill" : symbol).font(.system(size:19,weight:.medium))
                .frame(width:40,height:40).foregroundStyle(teal).background(mint,in:RoundedRectangle(cornerRadius:12))
            VStack(alignment:.leading,spacing:4) {
                Text(name).font(.system(size:15,weight:.semibold))
                Text(sub).font(.system(size:13)).foregroundStyle(muted).fixedSize(horizontal:false,vertical:true)
            }
            Spacer(minLength:2)
        }.padding(.vertical,5)
    }
    func panel<Content:View>(@ViewBuilder _ content:()->Content) -> some View {
        VStack(alignment:.leading,spacing:8,content:content).padding(16).frame(maxWidth:.infinity,alignment:.leading)
            .background(.white,in:RoundedRectangle(cornerRadius:18))
            .overlay(RoundedRectangle(cornerRadius:18).stroke(ink.opacity(0.08)))
    }
    func gateway(_ route:String) -> some View {
        Group {
            title(route == "relay" ? "已选择新版处理消息" : "正在使用原有服务","微信登录仍由本机原有服务管理。无需扫码，也不会启动第二个收信程序。")
            panel {
                row("arrow.left.arrow.right","用微信切换","发送 /新版 或 /旧版 切换，发送 /版本 查看当前状态。")
                Divider()
                row("text.bubble","只转发单行文字","新版核对主聊天和输入内容，原有窗口工具负责输入和发送。")
                Divider()
                row("lock","原绑定保持不变","选择旧版后，新版不再处理后续对话。退出本窗口不会停止原服务。")
            }
            Text("此处显示本机选择。请在微信发 /版本 确认服务在线。").foregroundStyle(muted)
        }
    }
    var welcome:some View {
        Group {
            title("在微信里，接着和 Muse 聊","用这台 Mac 连接微信与 Muse 主聊天。无需开发者密钥或蓝牙配对。")
            panel {
                row("macwindow","打开 Muse 主聊天","使用已经登录的 Mac 版 Muse，保留原有对话。")
                Divider()
                row("qrcode.viewfinder","扫码绑定专用机器人","只接收绑定用户的私聊文字。开始前请准备独立的测试环境。")
                Divider()
                row("arrow.left.arrow.right","确认后再双向同步","微信原文发给 Muse，主聊天的新回复自动转到微信。")
            }
            Text("建议先试离线演示。不会联网、读取聊天或请求系统权限。").font(.system(size:13)).foregroundStyle(muted)
        }
    }
    func bubble(_ text:String, mine:Bool) -> some View {
        HStack {
            if mine { Spacer() }
            Text(text).font(.system(size:15)).padding(.horizontal,16).padding(.vertical,12)
                .foregroundStyle(mine ? .white : ink)
                .background(mine ? teal : mint,in:RoundedRectangle(cornerRadius:14))
            if !mine { Spacer() }
        }
    }
    var demo:some View {
        Group {
            title("试试一条消息怎样来回","以下是预设示例。没有连接微信或 Muse，也不会发送真实消息。")
            panel {
                HStack {
                    Label("模拟微信对话",systemImage:"bubble.left.and.bubble.right")
                    Spacer()
                    Text("仅本机").foregroundStyle(muted)
                }.font(.system(size:13,weight:.medium))
                Divider()
                VStack(spacing:12) {
                    if c.demoStep == 0 {
                        Spacer()
                        Image(systemName:"paperplane").font(.system(size:26)).foregroundStyle(teal)
                        Text("点击下方「发送示例」，试着让 Muse 帮忙。").foregroundStyle(muted)
                        Spacer()
                    } else {
                        bubble("给我一个休息五分钟的好主意。",mine:true)
                        if c.demoStep >= 3 { bubble("去窗边看看远处，顺便给自己倒一杯水。",mine:false) }
                        else { Text("正在传递…").foregroundStyle(muted) }
                    }
                }.frame(maxWidth:.infinity,minHeight:128)
            }
            HStack { stage("收到微信",c.demoStep>=1);Spacer();stage("送入主聊天",c.demoStep>=2);Spacer();stage("转回微信",c.demoStep>=4) }
                .padding(.horizontal,8)
        }
    }
    func stage(_ s:String,_ done:Bool) -> some View {
        Label(s,systemImage:done ? "checkmark.circle.fill" : "circle").font(.system(size:13,weight:.medium)).foregroundStyle(done ? teal : muted)
    }
    var permission:some View {
        Group {
            title("准备一套独立的连接","请打开 Muse 的 Main Chat，保留几条可见消息，清空输入框。")
            panel {
                HStack {
                    row("macwindow",c.runningMuse ? "Muse 已运行" : "请先启动并登录 Muse","检查时会选中主聊天，不会发送文字。",c.runningMuse)
                    Button("刷新"){c.refresh()}.buttonStyle(.bordered)
                }
                Divider()
                HStack {
                    row("hand.raised",c.allowed ? "辅助功能已允许" : "允许辅助功能","系统权限较广，本应用仅操作 Muse。",c.allowed)
                    if !c.allowed { Button("打开设置"){ c.permission() }.buttonStyle(.bordered) }
                }
            }
            Toggle("我使用独立的微信机器人和 Muse 测试账号，不与其他桥接服务共用。",isOn:$c.isolate).toggleStyle(.checkbox)
            Text("共用机器人可能抢收消息。即使更换微信，使用相同的 Muse 主聊天也可能触发旧服务。").font(.system(size:12)).foregroundStyle(muted).fixedSize(horizontal:false,vertical:true)
        }
    }
    var login:some View {
        Group {
            title("用微信绑定一个机器人","只在微信里确认自己的机器人。二维码和验证码不会写入日志。")
            HStack(spacing:24) {
                ZStack {
                    RoundedRectangle(cornerRadius:16).fill(.white)
                    if let image = c.qr {
                        Image(nsImage:image).interpolation(.none).resizable().scaledToFit().padding(16)
                    } else if c.working { ProgressView() }
                    else { Image(systemName:"qrcode.viewfinder").font(.system(size:74)).foregroundStyle(teal) }
                }.frame(width:228,height:228)
                VStack(alignment:.leading,spacing:14) {
                    Text(c.status.isEmpty ? "准备好后点击「获取二维码」" : c.status).font(.system(size:16,weight:.semibold))
                    if c.askingPIN {
                        SecureField("微信验证码",text:$c.pin).textFieldStyle(.roundedBorder).onSubmit { c.verify() }
                        Button("提交验证码"){ c.verify() }.buttonStyle(.borderedProminent)
                    } else {
                        Text("需要你的微信账号具备机器人接入资格。\n\n登录凭据仅保存到这台 Mac 的钥匙串。扫码完成后仍需你确认才开始同步。").font(.system(size:14)).foregroundStyle(muted).lineSpacing(4)
                    }
                }
            }
        }
    }
    var ready:some View {
        Group {
            title("确认同步范围","已绑定本机专用微信。重新开始时只同步之后的新消息。")
            panel {
                row("arrow.up.right","微信 → Muse","只发送单行文字，不加任何编号。收到消息时可能把 Muse 切到前台。")
                Divider()
                row("arrow.down.left","Muse → 微信","包括主动提醒和其他设备触发的所有新文字回复。暂停期间不会补发。")
            }
            Toggle("我已确认两个账号及上述范围，允许主聊天新回复转发到绑定的微信。",isOn:$c.consent).toggleStyle(.checkbox)
            Toggle("登录 Mac 时打开本应用（仍需手动开启同步）",isOn:SwiftUI.Binding(get:{c.autoStart},set:{c.loginItem($0)})).toggleStyle(.checkbox)
        }
    }
    var live:some View {
        Group {
            title(c.confirmed ? "已确认手机收件" : "主聊天同步中",c.status)
            panel {
                row("bubble.left","微信收到 \(c.received) 条","只接受绑定用户的私聊。",c.received>0)
                Divider()
                row("macwindow","已提交给 Muse \(c.submitted) 条","有未发送的草稿时不会覆盖。",c.submitted>0)
                Divider()
                row("paperplane","微信接口接受 \(c.forwarded) 条","请在手机端核对是否已收到。",c.forwarded>0)
            }
            if c.forwarded > 0 && !c.confirmed {
                Button("我已在手机上收到回复"){ c.confirmed = true }.buttonStyle(.bordered)
            } else { Text("关闭窗口后仍可在菜单栏暂停同步。").foregroundStyle(muted) }
        }
    }
    @ViewBuilder var controls:some View {
        switch c.screen {
        case .welcome:
            Button("离线演示"){c.demo()}.buttonStyle(ActionStyle(primary:false))
            if let route = c.gatewayRoute {
                Spacer()
                Button("刷新"){c.refreshRoute()}.buttonStyle(ActionStyle(primary:false))
                Button(route == "relay" ? "切回旧版" : "使用新版"){c.switchRoute(route != "relay")}.buttonStyle(ActionStyle())
            } else {
            Button("清除本机连接"){forget = true}.buttonStyle(.plain).foregroundStyle(muted).font(.system(size:12))
            Spacer()
            Button("设置真实连接  →"){c.setup()}.buttonStyle(ActionStyle())
            }
        case .demo:
            Button("返回首页"){ c.home() }.buttonStyle(ActionStyle(primary:false))
            Spacer()
            Button(c.demoStep == 4 ? "再试一次" : "发送示例"){ c.demoStep = 0; c.play() }.buttonStyle(ActionStyle()).disabled((1...3).contains(c.demoStep))
        case .permission:
            Button("返回"){ c.home() }.buttonStyle(ActionStyle(primary:false))
            Spacer()
            if c.working { ProgressView().controlSize(.small) }
            Button("检查主聊天  →"){ c.checkWindow() }.buttonStyle(ActionStyle()).disabled(c.working || !c.isolate)
        case .login:
            Button(c.working ? "取消扫码" : "返回"){ c.setup() }.buttonStyle(ActionStyle(primary:false))
            Spacer()
            if !c.working { Button("获取二维码"){ c.scan() }.buttonStyle(ActionStyle()) }
        case .ready:
            Button("返回首页"){ c.home() }.buttonStyle(ActionStyle(primary:false))
            Button("解除绑定"){ forget = true }.buttonStyle(.plain).foregroundStyle(.red)
            Spacer()
            if c.working { ProgressView().controlSize(.small) }
            Button("开启同步"){ c.connect() }.buttonStyle(ActionStyle()).disabled(!c.consent || c.working)
        case .live:
            Button("解除绑定"){ forget = true }.buttonStyle(ActionStyle(primary:false))
            Spacer()
            Button("暂停同步"){stop = true}.buttonStyle(ActionStyle())
        }
    }
    var help:some View {
        VStack(alignment:.leading,spacing:14) {
            Text("使用前须知").font(.title2.bold())
            Text("请使用独立账号测试。Muse 能调用你已授权的工具，请像保护主聊天一样保护绑定的微信。")
            Text("仅支持英文界面的 Main Chat 与单行文字。窗口不可读、Mac 睡眠或微信授权过期都可能导致漏发。未确认发送结果时不会自动重发。")
            Text("应用不保存聊天正文。微信与 Muse 仍按各自规则处理消息。清除本机连接后，请在系统设置中手动关闭辅助功能权限。")
            Text("独立开发的非官方工具  ·  0.1.2").foregroundStyle(muted)
        }.font(.system(size:14)).lineSpacing(3).frame(width:326).fixedSize(horizontal:false,vertical:true).padding(22)
    }
}
