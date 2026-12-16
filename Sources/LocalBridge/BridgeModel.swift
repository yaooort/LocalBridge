import AppKit
import BridgeCore
import Combine
import ServiceManagement

enum ConnectionState: Equatable {
    case idle, connecting, connected, reconnecting, failed
    var title: String {
        switch self {
        case .idle: return "等待连接"
        case .connecting: return "正在建立连接"
        case .connected: return "网络桥接运行中"
        case .reconnecting: return "等待重新连接"
        case .failed: return "连接未成功"
        }
    }
    var menuTitle: String {
        switch self {
        case .idle: return "未连接"
        case .connecting: return "连接中"
        case .connected: return "运行中"
        case .reconnecting: return "重连中"
        case .failed: return "需处理"
        }
    }
}

struct LogEntry: Identifiable {
    enum Level { case info, success, error }
    let id = UUID()
    let time = Date()
    let message: String
    let level: Level
}

@MainActor final class BridgeModel: ObservableObject {
    @Published var configuration: TunnelConfiguration {
        didSet { saveConfiguration() }
    }
    @Published var sshPassword = ""
    @Published private(set) var state: ConnectionState = .idle
    @Published private(set) var wantsConnection = false
    @Published private(set) var connectedSince: Date?
    @Published private(set) var errorMessage: String?
    @Published private(set) var statusDetail = "准备好服务器信息，即可共享这台 Mac 的网络。"
    @Published private(set) var logs: [LogEntry] = []
    @Published private(set) var loginEnabled = false
    @Published private(set) var loginRequiresApproval = false
    @Published var selectedTab = DashboardTab.connection
    @Published var toast: String?
    var onOpenWindow: (() -> Void)?

    private var session: SSHSession?
    private var sessionID = UUID()
    private var activeConfiguration: TunnelConfiguration?
    private var retryTask: Task<Void, Never>?
    private var reconnectAttempt = 0
    private var retryable = true
    private var sleeping = false
    private let settingsKey = "LocalBridge.configuration.v1"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: settingsKey),
           let saved = try? JSONDecoder().decode(TunnelConfiguration.self, from: data) {
            configuration = saved
        } else {
            configuration = TunnelConfiguration()
        }
        let migrationKey = "LocalBridge.defaultSSHFields.v2"
        if !defaults.bool(forKey: migrationKey) {
            if configuration.username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                configuration.username = "root"
            }
            if configuration.sshPort.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                configuration.sshPort = "22"
            }
            saveConfiguration()
            defaults.set(true, forKey: migrationKey)
        }
        refreshLoginState()
        appendLog("LocalBridge 已就绪。关闭窗口后，仍可从顶部菜单栏访问。")
    }

    var displayConfiguration: TunnelConfiguration { activeConfiguration ?? configuration }
    var hasConfiguration: Bool { !configuration.host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    var proxyURL: String { displayConfiguration.proxyURL }

    func connect() {
        guard !wantsConnection else { return }
        do {
            let validated = try configuration.validated()
            if !validated.identityFile.isEmpty {
                let path = NSString(string: validated.identityFile).expandingTildeInPath
                guard FileManager.default.isReadableFile(atPath: path) else {
                    throw ConfigurationError("无法读取选择的密钥文件，请重新选择。")
                }
            }
            configuration = validated
            activeConfiguration = validated
            reconnectAttempt = 0
            wantsConnection = true
            startSession()
        } catch {
            state = .failed
            errorMessage = error.localizedDescription
            statusDetail = error.localizedDescription
            appendLog(error.localizedDescription, level: .error)
        }
    }

    func disconnect() {
        wantsConnection = false
        retryTask?.cancel()
        retryTask = nil
        sessionID = UUID()
        session?.stop()
        session = nil
        activeConfiguration = nil
        connectedSince = nil
        errorMessage = nil
        state = .idle
        statusDetail = "连接已停止，可以随时重新开启。"
        appendLog("已停止桥接，并关闭 SSH 隧道。")
    }

    private func startSession() {
        guard wantsConnection, !sleeping, let config = activeConfiguration else { return }
        retryTask = nil
        errorMessage = nil
        retryable = true
        state = .connecting
        statusDetail = sshPassword.isEmpty
            ? "正在连接 \(config.destination)，需要认证时会弹出窗口。"
            : "正在连接 \(config.destination)，将使用填写的 SSH 密码。"
        let id = UUID()
        sessionID = id
        let transport = SSHSession(configuration: config)
        transport.onEvent = { [weak self] event in
            guard let self, self.sessionID == id, self.wantsConnection else { return }
            switch event {
            case .authenticated:
                self.statusDetail = "SSH 认证成功，正在建立服务器代理端口。"
                self.appendLog("SSH 身份认证成功。", level: .success)
            case .ready:
                self.state = .connected
                self.connectedSince = Date()
                self.reconnectAttempt = 0
                self.errorMessage = nil
                self.statusDetail = "服务器代理端口已就绪，Python 可通过这台 Mac 联网。"
                self.appendLog("桥接已启动：\(config.proxyURL)", level: .success)
            case .failure(let message, let canRetry):
                self.retryable = self.retryable && canRetry
                self.errorMessage = message
                self.statusDetail = message
                self.appendLog(message, level: .error)
            case .diagnostic(let message):
                self.appendLog(message)
            }
        }
        transport.onExit = { [weak self] code in
            guard let self, self.sessionID == id else { return }
            self.session = nil
            self.connectedSince = nil
            guard self.wantsConnection else { return }
            self.appendLog("SSH 连接已结束（\(code)）。", level: .error)
            if config.autoReconnect && self.retryable {
                self.scheduleReconnect()
            } else {
                self.wantsConnection = false
                self.activeConfiguration = nil
                self.state = .failed
                if self.errorMessage == nil {
                    self.errorMessage = "连接已断开，请检查网络后重新连接。"
                }
                self.statusDetail = self.errorMessage ?? "连接已断开。"
            }
        }
        session = transport
        let helper = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/LocalBridgeAskPass")
        do {
            try transport.start(configuration: config, askPassURL: FileManager.default.isExecutableFile(atPath: helper.path) ? helper : nil, password: sshPassword.isEmpty ? nil : sshPassword)
            appendLog("正在建立到 \(config.destination) 的 SSH 隧道…")
        } catch {
            session = nil
            wantsConnection = false
            activeConfiguration = nil
            state = .failed
            errorMessage = error.localizedDescription
            statusDetail = error.localizedDescription
            appendLog(error.localizedDescription, level: .error)
        }
    }

    private func scheduleReconnect() {
        reconnectAttempt += 1
        let delay = min(30, 3 * (1 << min(reconnectAttempt - 1, 4)))
        state = .reconnecting
        statusDetail = "连接中断，将在 \(delay) 秒后自动重试（第 \(reconnectAttempt) 次）。"
        appendLog(statusDetail)
        retryTask = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: UInt64(delay) * 1_000_000_000) }
            catch { return }
            guard let self, self.wantsConnection, !Task.isCancelled else { return }
            self.startSession()
        }
    }

    func willSleep() {
        sleeping = true
        guard wantsConnection else { return }
        retryTask?.cancel()
        sessionID = UUID()
        session?.stop()
        session = nil
        connectedSince = nil
        state = .reconnecting
        statusDetail = "Mac 休眠中，唤醒后会自动恢复连接。"
        appendLog("Mac 即将休眠，已暂停桥接。")
    }

    func didWake() {
        sleeping = false
        guard wantsConnection else { return }
        retryTask?.cancel()
        statusDetail = "Mac 已唤醒，正在恢复网络连接…"
        retryTask = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 2_000_000_000) }
            catch { return }
            guard let self, self.wantsConnection, !Task.isCancelled else { return }
            self.startSession()
        }
    }

    func setLoginEnabled(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            refreshLoginState()
        } catch {
            refreshLoginState()
            appendLog("无法更新登录启动：\(error.localizedDescription)", level: .error)
            showToast("无法修改登录项，请在系统设置中检查。")
        }
    }

    func refreshLoginState() {
        let status = SMAppService.mainApp.status
        loginEnabled = status == .enabled || status == .requiresApproval
        loginRequiresApproval = status == .requiresApproval
    }

    func openLoginSettings() { SMAppService.openSystemSettingsLoginItems() }

    func chooseIdentity() {
        let panel = NSOpenPanel()
        panel.title = "选择 SSH 私钥"
        panel.message = "私钥只由系统 SSH 使用，LocalBridge 不读取或复制其内容。"
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ssh")
        if panel.runModal() == .OK, let url = panel.url { configuration.identityFile = url.path }
    }

    func copy(_ value: String, notice: String = "已复制") {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
        showToast(notice)
    }

    func showToast(_ message: String) {
        toast = message
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if self?.toast == message { self?.toast = nil }
        }
    }

    func clearLogs() { logs.removeAll() }

    func appendLog(_ message: String, level: LogEntry.Level = .info) {
        logs.append(LogEntry(message: message, level: level))
        if logs.count > 250 { logs.removeFirst(logs.count - 250) }
    }

    private func saveConfiguration() {
        if let data = try? JSONEncoder().encode(configuration) {
            defaults.set(data, forKey: settingsKey)
        }
    }
}
