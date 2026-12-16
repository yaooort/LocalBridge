import SwiftUI
import AppKit
import BridgeCore

enum DashboardTab: String, CaseIterable {
    case connection = "连接设置", usage = "使用方法", logs = "运行日志"
    var icon: String {
        switch self {
        case .connection: return "slider.horizontal.3"
        case .usage: return "curlybraces"
        case .logs: return "text.alignleft"
        }
    }
}

enum Palette {
    static let background = Color(red: 0.961, green: 0.969, blue: 0.961)
    static let ink = Color(red: 0.12, green: 0.20, blue: 0.18)
    static let muted = Color(red: 0.46, green: 0.52, blue: 0.49)
    static let accent = Color(red: 0.12, green: 0.47, blue: 0.36)
    static let border = Color(red: 0.88, green: 0.91, blue: 0.88)
    static let field = Color(red: 0.975, green: 0.980, blue: 0.974)
}

extension ConnectionState {
    var color: Color {
        switch self {
        case .connected: return Color(red: 0.47, green: 0.93, blue: 0.65)
        case .failed: return Color(red: 1, green: 0.72, blue: 0.40)
        case .connecting, .reconnecting: return Color(red: 0.98, green: 0.86, blue: 0.48)
        case .idle: return Color(red: 0.66, green: 0.76, blue: 0.70)
        }
    }
}

struct DashboardView: View {
    @ObservedObject var model: BridgeModel

    var body: some View {
        VStack(spacing: 0) {
            header
            VStack(spacing: 16) {
                StatusHero(model: model)
                RouteStrip(model: model)
                tabs
            }
            .padding(.horizontal, 30)
            ScrollView {
                Group {
                    switch model.selectedTab {
                    case .connection: connectionContent
                    case .usage: UsageView(model: model)
                    case .logs: LogsView(model: model)
                    }
                }
                .padding(.horizontal, 30)
                .padding(.top, 18)
                .padding(.bottom, 24)
            }
            footer
        }
        .background(Palette.background)
        .foregroundStyle(Palette.ink)
        .font(.system(size: 13))
        .preferredColorScheme(.light)
        .ignoresSafeArea(.container, edges: .top)
        .overlay(alignment: .bottom) {
            if let toast = model.toast {
                Label(toast, systemImage: "checkmark.circle.fill")
                    .font(.system(size: 12, weight: .medium))
                    .padding(.horizontal, 18).padding(.vertical, 11)
                    .background(Palette.ink, in: Capsule()).foregroundStyle(.white)
                    .padding(.bottom, 44)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .animation(.easeInOut(duration: 0.18), value: model.toast)
    }

    private var header: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 12).fill(Palette.accent.gradient)
                Image(systemName: "arrow.left.arrow.right").font(.system(size: 20, weight: .semibold)).foregroundStyle(.white)
            }.frame(width: 43, height: 43)
            VStack(alignment: .leading, spacing: 3) {
                Text("LocalBridge").font(.system(size: 22, weight: .bold, design: .rounded)).tracking(-0.5)
                Text("把这台 Mac 的网络，分享给服务器").font(.system(size: 11)).foregroundStyle(Palette.muted)
            }
            Spacer()
            Label("菜单栏常驻", systemImage: "menubar.rectangle")
                .font(.system(size: 11, weight: .medium)).foregroundStyle(Palette.muted)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(.white.opacity(0.7), in: Capsule())
        }
        .padding(.horizontal, 30).padding(.top, 36).padding(.bottom, 18)
    }

    private var tabs: some View {
        HStack(spacing: 6) {
            ForEach(DashboardTab.allCases, id: \.self) { tab in
                Button {
                    model.selectedTab = tab
                } label: {
                    Label(tab.rawValue, systemImage: tab.icon)
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 15).padding(.vertical, 10)
                        .foregroundStyle(model.selectedTab == tab ? Palette.accent : Palette.muted)
                        .background(model.selectedTab == tab ? .white : Color.clear, in: RoundedRectangle(cornerRadius: 9))
                        .shadow(color: .black.opacity(model.selectedTab == tab ? 0.035 : 0), radius: 4, y: 2)
                }.buttonStyle(.plain)
            }
            Spacer()
            Text("SSH 加密传输").font(.system(size: 11)).foregroundStyle(Palette.muted)
            Image(systemName: "lock.shield").foregroundStyle(Palette.accent)
        }
        .padding(4).background(Palette.border.opacity(0.40), in: RoundedRectangle(cornerRadius: 12))
    }

    private var connectionContent: some View {
        HStack(alignment: .top, spacing: 18) {
            ConfigurationCard(model: model).frame(maxWidth: .infinity)
            VStack(spacing: 16) {
                EndpointCard(model: model)
                BehaviorCard(model: model)
            }.frame(width: 300)
        }
    }

    private var footer: some View {
        HStack(spacing: 5) {
            Circle().fill(Palette.accent.opacity(0.55)).frame(width: 5, height: 5)
            Text("关掉窗口，连接仍在。点击顶部菜单栏即可回来。")
            Spacer()
            Text("LOCALBRIDGE  /  1.0").tracking(1.2).font(.system(size: 9, weight: .medium, design: .monospaced))
        }
        .font(.system(size: 10)).foregroundStyle(Palette.muted)
        .padding(.horizontal, 32).padding(.vertical, 13)
        .background(.white.opacity(0.55))
    }
}

struct StatusHero: View {
    @ObservedObject var model: BridgeModel
    var body: some View {
        HStack(spacing: 20) {
            ZStack {
                Circle().stroke(.white.opacity(0.08), lineWidth: 1).frame(width: 72, height: 72)
                Circle().fill(.white.opacity(0.08)).frame(width: 56, height: 56)
                Image(systemName: model.state == .connected ? "checkmark.shield" : "network")
                    .font(.system(size: 26, weight: .light)).foregroundStyle(model.state.color)
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 7) {
                    Circle().fill(model.state.color).frame(width: 6, height: 6)
                        .shadow(color: model.state.color.opacity(0.5), radius: 5)
                    Text("\(model.state == .connected ? "CONNECTED" : model.state == .idle ? "READY WHEN YOU ARE" : "CONNECTION STATUS")")
                        .font(.system(size: 9, weight: .medium, design: .monospaced)).tracking(1.8)
                        .foregroundStyle(model.state.color)
                    if let date = model.connectedSince {
                        Text("·").foregroundStyle(.white.opacity(0.4))
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            Text(uptime(from: date, to: context.date)).monospacedDigit()
                                .font(.system(size: 10, design: .monospaced)).foregroundStyle(.white.opacity(0.6))
                        }
                    }
                }
                Text(model.state.title).font(.system(size: 25, weight: .semibold)).tracking(0.4)
                    .foregroundStyle(.white)
                Text(model.statusDetail).font(.system(size: 11)).foregroundStyle(.white.opacity(0.62))
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button {
                if model.wantsConnection { model.disconnect() } else { model.connect() }
            } label: {
                HStack(spacing: 9) {
                    if model.state == .connecting {
                        ProgressView().controlSize(.small).tint(Palette.ink)
                    } else {
                        Image(systemName: model.wantsConnection ? "stop.fill" : "power")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    Text(model.wantsConnection ? "停止连接" : "启动连接").font(.system(size: 13, weight: .semibold))
                }
                .foregroundStyle(Palette.ink).padding(.horizontal, 23).frame(height: 43)
                .background(Color(red: 0.87, green: 0.96, blue: 0.80), in: Capsule())
            }.buttonStyle(.plain).keyboardShortcut(.return, modifiers: .command)
        }
        .padding(.horizontal, 26).padding(.vertical, 20)
        .frame(minHeight: 130)
        .background {
            GeometryReader { proxy in
                ZStack(alignment: .trailing) {
                    LinearGradient(colors: [Color(red: 0.10, green: 0.22, blue: 0.19), Color(red: 0.14, green: 0.33, blue: 0.26)], startPoint: .leading, endPoint: .trailing)
                    ForEach(0..<4) { index in
                        Circle().stroke(.white.opacity(0.035), lineWidth: 1)
                            .frame(width: CGFloat(170 + index * 85), height: CGFloat(170 + index * 85))
                            .offset(x: 90, y: 50)
                    }
                }.frame(width: proxy.size.width, height: proxy.size.height).clipped()
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 19))
    }

    private func uptime(from: Date, to: Date) -> String {
        let seconds = max(0, Int(to.timeIntervalSince(from)))
        return String(format: "%02d:%02d:%02d", seconds / 3600, (seconds / 60) % 60, seconds % 60)
    }
}

struct RouteStrip: View {
    @ObservedObject var model: BridgeModel
    var body: some View {
        HStack(spacing: 13) {
            routeNode("server.rack", title: "你的服务器", subtitle: model.configuration.host.isEmpty ? "Python / HTTP 请求" : model.displayConfiguration.host)
            connector("SSH 隧道")
            routeNode("laptopcomputer", title: "这台 Mac", subtitle: model.configuration.routeMode == .direct ? "使用本机网络" : "本机代理 :\(model.configuration.localProxyPort)")
            connector("网络出口")
            routeNode("globe.asia.australia", title: "互联网", subtitle: "目标网站 / API")
        }
        .padding(.horizontal, 24).padding(.vertical, 12)
        .background(.white.opacity(0.62), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Palette.border.opacity(0.65), lineWidth: 1))
    }

    private func routeNode(_ icon: String, title: String, subtitle: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 21, weight: .light)).foregroundStyle(Palette.accent)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 11, weight: .semibold))
                Text(subtitle).font(.system(size: 9)).foregroundStyle(Palette.muted).lineLimit(1)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func connector(_ text: String) -> some View {
        VStack(spacing: 4) {
            Text(text).font(.system(size: 8)).foregroundStyle(Palette.muted)
            HStack(spacing: 0) {
                Rectangle().fill(Palette.accent.opacity(model.state == .connected ? 0.4 : 0.18)).frame(height: 1)
                Image(systemName: "chevron.right").font(.system(size: 8, weight: .semibold)).foregroundStyle(Palette.accent.opacity(0.5))
            }
        }.frame(width: 65)
    }
}

struct ConfigurationCard: View {
    @ObservedObject var model: BridgeModel
    @State private var showAdvanced = false

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            CardHeading(icon: "externaldrive.connected.to.line.below", title: "连接到服务器", subtitle: "填写服务器信息，即可一键连接")
            VStack(spacing: 16) {
                HStack(alignment: .top, spacing: 14) {
                    InputField(title: "服务器地址", placeholder: "IP、域名或 SSH 别名", text: $model.configuration.host)
                    InputField(title: "SSH 用户名", placeholder: "留空使用 SSH 配置", text: $model.configuration.username).frame(width: 170)
                }
                HStack(alignment: .top, spacing: 14) {
                    PasswordField(text: $model.sshPassword)
                    InputField(title: "SSH 端口", placeholder: "22", text: $model.configuration.sshPort).frame(width: 85)
                        .help("默认 22，清空可使用 SSH 别名中的端口。")
                    InputField(title: "服务器代理端口", placeholder: "18080", text: $model.configuration.remotePort).frame(width: 120)
                }
                Rectangle().fill(Palette.border).frame(height: 1)
                VStack(alignment: .leading, spacing: 9) {
                    Text("网络出口").font(.system(size: 11, weight: .semibold))
                    HStack(spacing: 8) {
                        routeOption(.direct, icon: "wifi", title: "Mac 本机网络")
                        routeOption(.localProxy, icon: "point.3.connected.trianglepath.dotted", title: "本机已有代理")
                    }
                    Text(model.configuration.routeMode == .direct
                         ? "直接使用这台 Mac 的网络，无需安装其他代理。"
                         : "转接 Clash、Surge 等软件的 HTTP / SOCKS 代理端口。")
                        .font(.system(size: 10)).foregroundStyle(Palette.muted)
                }
                if model.configuration.routeMode == .localProxy {
                    HStack(alignment: .bottom, spacing: 14) {
                        InputField(title: "本机代理端口", placeholder: "7890", text: $model.configuration.localProxyPort)
                        VStack(alignment: .leading, spacing: 8) {
                            Text("代理协议").font(.system(size: 11, weight: .semibold))
                            Picker("代理协议", selection: $model.configuration.localProxyProtocol) {
                                Text("HTTP / Mixed").tag(LocalProxyProtocol.http)
                                Text("SOCKS5").tag(LocalProxyProtocol.socks5)
                            }.labelsHidden().frame(height: 40)
                        }.frame(width: 170)
                    }
                }
                DisclosureGroup(isExpanded: $showAdvanced) {
                    VStack(alignment: .leading, spacing: 9) {
                        HStack(spacing: 8) {
                            TextField("自动使用 SSH 配置和系统密钥", text: $model.configuration.identityFile)
                                .textFieldStyle(.plain).font(.system(size: 11))
                                .padding(11).background(Palette.field, in: RoundedRectangle(cornerRadius: 8))
                                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Palette.border, lineWidth: 1))
                            Button("选择…") { model.chooseIdentity() }.controlSize(.small)
                            if !model.configuration.identityFile.isEmpty {
                                Button { model.configuration.identityFile = "" } label: { Image(systemName: "xmark.circle.fill") }
                                    .buttonStyle(.plain).foregroundStyle(Palette.muted).help("恢复使用默认密钥")
                            }
                        }
                        Text("支持 ~/.ssh/config 与 SSH agent；需要密码时会自动弹窗。")
                            .font(.system(size: 10)).foregroundStyle(Palette.muted)
                    }.padding(.top, 10)
                } label: {
                    Text("高级选项 · SSH 密钥").font(.system(size: 11)).foregroundStyle(Palette.muted)
                }.tint(Palette.muted)
            }
            .disabled(model.wantsConnection)
            if model.wantsConnection {
                Label("停止连接后可以修改配置", systemImage: "lock")
                    .font(.system(size: 10)).foregroundStyle(Palette.muted)
            }
        }.padding(23).cardSurface()
    }

    private func routeOption(_ mode: RouteMode, icon: String, title: String) -> some View {
        Button { model.configuration.routeMode = mode } label: {
            HStack(spacing: 7) {
                Image(systemName: icon).font(.system(size: 13))
                Text(title).font(.system(size: 11, weight: .medium))
                Spacer(minLength: 0)
                if model.configuration.routeMode == mode { Image(systemName: "checkmark.circle.fill").font(.system(size: 11)) }
            }
            .foregroundStyle(model.configuration.routeMode == mode ? Palette.accent : Palette.muted)
            .padding(.horizontal, 12).frame(height: 43)
            .background(model.configuration.routeMode == mode ? Palette.accent.opacity(0.06) : Palette.field, in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(model.configuration.routeMode == mode ? Palette.accent.opacity(0.4) : Palette.border, lineWidth: 1))
        }.buttonStyle(.plain)
    }
}

struct PasswordField: View {
    @Binding var text: String
    @State private var revealed = false
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 5) {
                Text("SSH 密码").font(.system(size: 11, weight: .semibold))
                Text("可选").font(.system(size: 9)).foregroundStyle(Palette.muted)
            }
            HStack(spacing: 8) {
                Group {
                    if revealed { TextField("输入服务器登录密码", text: $text) }
                    else { SecureField("输入服务器登录密码", text: $text) }
                }.textFieldStyle(.plain).font(.system(size: 12))
                Button { revealed.toggle() } label: {
                    Image(systemName: revealed ? "eye.slash" : "eye").font(.system(size: 11)).foregroundStyle(Palette.muted)
                }.buttonStyle(.plain).help(revealed ? "隐藏密码" : "显示密码")
            }
            .padding(.horizontal, 12).frame(height: 40)
            .background(Palette.field, in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(Palette.border, lineWidth: 1))
            Text("仅本次运行保留，留空可使用密钥或弹窗认证")
                .font(.system(size: 9)).foregroundStyle(Palette.muted).lineLimit(1).minimumScaleFactor(0.8)
        }
    }
}

struct InputField: View {
    let title: String
    let placeholder: String
    @Binding var text: String
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 11, weight: .semibold))
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain).font(.system(size: 12)).padding(.horizontal, 12).frame(height: 40)
                .background(Palette.field, in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(Palette.border, lineWidth: 1))
        }
    }
}

struct EndpointCard: View {
    @ObservedObject var model: BridgeModel
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            CardHeading(icon: "link", title: "服务器代理地址", subtitle: "在服务器上的 Python 中使用")
            HStack(spacing: 6) {
                Text(model.proxyURL).font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(Palette.accent).textSelection(.enabled).lineLimit(1).minimumScaleFactor(0.75)
                Spacer(minLength: 0)
                CopyButton { model.copy(model.proxyURL, notice: "代理地址已复制") }
            }
            .padding(11).background(Palette.accent.opacity(0.06), in: RoundedRectangle(cornerRadius: 9))
            Button {
                model.selectedTab = .usage
            } label: {
                HStack {
                    Text("查看 Python 接入示例").font(.system(size: 11, weight: .medium))
                    Spacer()
                    Image(systemName: "arrow.up.right").font(.system(size: 10, weight: .semibold))
                }.foregroundStyle(Palette.accent)
            }.buttonStyle(.plain)
        }.padding(20).cardSurface()
    }
}

struct BehaviorCard: View {
    @ObservedObject var model: BridgeModel
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("让连接随时就绪").font(.system(size: 13, weight: .semibold))
            preference("断线自动重连", detail: "网络恢复后，自动重新连接", value: $model.configuration.autoReconnect)
                .disabled(model.wantsConnection)
            preference("启动后自动连接", detail: "使用上次保存的服务器配置", value: $model.configuration.connectOnLaunch)
            preference("登录时启动", detail: model.loginRequiresApproval ? "需要在系统设置中允许" : "登录 macOS 后在菜单栏待命",
                       value: Binding(get: { model.loginEnabled }, set: { model.setLoginEnabled($0) }))
            if model.loginRequiresApproval {
                Button("打开登录项设置") { model.openLoginSettings() }.font(.system(size: 10)).tint(Palette.accent)
            }
        }.padding(20).cardSurface()
    }

    private func preference(_ title: String, detail: String, value: Binding<Bool>) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 11, weight: .medium))
                Text(detail).font(.system(size: 9)).foregroundStyle(Palette.muted)
            }
            Spacer(minLength: 0)
            Toggle(title, isOn: value).labelsHidden().toggleStyle(.switch).controlSize(.mini).tint(Palette.accent)
        }
    }
}

struct UsageView: View {
    @ObservedObject var model: BridgeModel
    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            HStack(spacing: 10) {
                Image(systemName: "info.circle").foregroundStyle(Palette.accent)
                Text("下面的代码在服务器上运行；LocalBridge 在 Mac 后台维持连接。")
                    .font(.system(size: 12)).foregroundStyle(Palette.muted)
            }.padding(.bottom, 2)
            CodeCard(title: "01  ·  安装 Python 依赖", note: "在运行脚本的 Python 环境中安装", code: "python3 -m pip install 'requests[socks]'", model: model)
            CodeCard(title: "02  ·  在 Python 中指定代理", note: "此示例返回请求使用的公网出口 IP", code: model.displayConfiguration.pythonExample, model: model)
            CodeCard(title: "也可以通过环境变量配置", note: "适用于遵循 HTTP_PROXY / HTTPS_PROXY 的程序", code: model.displayConfiguration.environmentExample, model: model)
            CodeCard(title: "快速检查代理", note: "可与 Mac 本机查询到的出口 IP 对照", code: model.displayConfiguration.curlExample, model: model)
            VStack(alignment: .leading, spacing: 7) {
                Text("使用小提示").font(.system(size: 12, weight: .semibold))
                Text("• Mac 保持联网，休眠时桥接会暂停，唤醒后自动恢复。\n• 代理默认只监听服务器的 127.0.0.1，无需开放公网代理端口。\n• Python 在 Docker 中运行时，需配置容器访问宿主机代理端口。\n• 系统代理软件请选「本机已有代理」，并填写它实际监听的端口。")
                    .font(.system(size: 11)).foregroundStyle(Palette.muted).lineSpacing(5)
            }.padding(20).frame(maxWidth: .infinity, alignment: .leading).cardSurface()
        }
    }
}

struct LogsView: View {
    @ObservedObject var model: BridgeModel
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                CardHeading(icon: "text.alignleft", title: "运行日志", subtitle: "最近 250 条记录，仅保留在本次运行中")
                Spacer()
                Button("复制") {
                    model.copy(model.logs.map { "\($0.time.formatted(date: .omitted, time: .standard))  \($0.message)" }.joined(separator: "\n"), notice: "日志已复制")
                }.controlSize(.small)
                Button("清空") { model.clearLogs() }.controlSize(.small)
            }
            if model.logs.isEmpty {
                Text("暂无日志，启动连接后会在这里显示。").foregroundStyle(Palette.muted).padding(.vertical, 30)
            }
            ForEach(model.logs.reversed()) { entry in
                HStack(alignment: .top, spacing: 12) {
                    Text(entry.time.formatted(date: .omitted, time: .standard))
                        .font(.system(size: 10, design: .monospaced)).foregroundStyle(Palette.muted).frame(width: 65, alignment: .leading)
                    Circle().fill(entry.level == .error ? Color.orange : entry.level == .success ? Palette.accent : Palette.muted.opacity(0.4))
                        .frame(width: 5, height: 5).padding(.top, 4)
                    Text(entry.message).font(.system(size: 11)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }.padding(23).frame(maxWidth: .infinity, alignment: .leading).cardSurface()
    }
}

struct MenuPopover: View {
    @ObservedObject var model: BridgeModel
    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            HStack {
                Label("LocalBridge", systemImage: "arrow.left.arrow.right").font(.system(size: 14, weight: .semibold, design: .rounded))
                Spacer()
                Circle().fill(model.state == .connected ? Palette.accent : model.state == .failed ? .orange : .gray.opacity(0.5)).frame(width: 7, height: 7)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(model.state.title).font(.system(size: 20, weight: .semibold))
                Text(model.statusDetail).font(.system(size: 11)).foregroundStyle(Palette.muted).lineLimit(3)
            }
            if model.state == .connected {
                Button { model.copy(model.proxyURL) } label: {
                    HStack {
                        Text(model.proxyURL).font(.system(size: 11, design: .monospaced))
                        Spacer()
                        Image(systemName: "doc.on.doc")
                    }.foregroundStyle(Palette.accent)
                }.buttonStyle(.plain)
            }
            Button {
                if model.wantsConnection { model.disconnect() } else { model.connect() }
            } label: {
                Label(model.wantsConnection ? "停止连接" : "启动连接", systemImage: model.wantsConnection ? "stop.fill" : "power")
                    .font(.system(size: 12, weight: .semibold)).frame(maxWidth: .infinity).frame(height: 38)
                    .foregroundStyle(.white).background(Palette.accent, in: RoundedRectangle(cornerRadius: 9))
            }.buttonStyle(.plain)
            Divider()
            HStack {
                Button("打开控制面板") { model.onOpenWindow?() }.buttonStyle(.plain).foregroundStyle(Palette.accent)
                Spacer()
                Button("退出") { NSApp.terminate(nil) }.buttonStyle(.plain).foregroundStyle(Palette.muted)
            }.font(.system(size: 11))
        }.padding(22).frame(width: 344).background(Palette.background).foregroundStyle(Palette.ink).preferredColorScheme(.light)
    }
}

struct CardHeading: View {
    let icon: String
    let title: String
    let subtitle: String
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).font(.system(size: 15)).foregroundStyle(Palette.accent).padding(.top, 2)
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.system(size: 14, weight: .semibold))
                Text(subtitle).font(.system(size: 10)).foregroundStyle(Palette.muted)
            }
        }
    }
}

struct CodeCard: View {
    let title: String
    let note: String
    let code: String
    @ObservedObject var model: BridgeModel
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.system(size: 12, weight: .semibold))
                    Text(note).font(.system(size: 10)).foregroundStyle(Palette.muted)
                }
                Spacer()
                Button { model.copy(code, notice: "代码已复制") } label: { Label("复制", systemImage: "doc.on.doc").font(.system(size: 10)) }
                    .buttonStyle(.plain).foregroundStyle(Palette.accent)
            }
            Text(code).font(.system(size: 11, design: .monospaced)).lineSpacing(5)
                .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                .padding(17).background(Palette.field, in: RoundedRectangle(cornerRadius: 10))
        }.padding(20).cardSurface()
    }
}

struct CopyButton: View {
    var action: () -> Void
    var body: some View {
        Button(action: action) { Image(systemName: "doc.on.doc").font(.system(size: 11)) }
            .buttonStyle(.plain).foregroundStyle(Palette.accent).help("复制代理地址")
    }
}

extension View {
    func cardSurface() -> some View {
        self.background(.white, in: RoundedRectangle(cornerRadius: 15))
            .overlay(RoundedRectangle(cornerRadius: 15).stroke(Palette.border.opacity(0.7), lineWidth: 1))
            .shadow(color: .black.opacity(0.018), radius: 10, x: 0, y: 4)
    }
}
