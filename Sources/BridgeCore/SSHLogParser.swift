import Foundation

public enum SSHEvent: Equatable, Sendable {
    case authenticated
    case ready
    case failure(String, retryable: Bool)
    case diagnostic(String)
}

public struct SSHLogParser: Sendable {
    private var pending = Data()
    private let remotePort: String
    public init(remotePort: String) { self.remotePort = remotePort }

    public mutating func consume(_ data: Data, final: Bool = false) -> [SSHEvent] {
        pending.append(data)
        var lines: [String] = []
        while let newline = pending.firstIndex(of: 10) {
            lines.append(String(decoding: pending[..<newline], as: UTF8.self))
            pending.removeSubrange(...newline)
        }
        if final && !pending.isEmpty {
            lines.append(String(decoding: pending, as: UTF8.self))
            pending.removeAll()
        }
        // Bound memory even if a misbehaving child emits no newline.
        if pending.count > 64 * 1024 { pending.removeAll() }
        return lines.compactMap(parse)
    }

    private func parse(_ raw: String) -> SSHEvent? {
        let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty else { return nil }
        if line.contains("remote forward success for:"),
           line.range(of: "listen 127\\.0\\.0\\.1[: ]\(NSRegularExpression.escapedPattern(for: remotePort))(?:[, ]|$)", options: .regularExpression) != nil {
            return .ready
        }
        if line.contains("Authenticated to ") { return .authenticated }
        if line.contains("REMOTE HOST IDENTIFICATION HAS CHANGED") {
            return .failure("服务器指纹发生变化。请先核实服务器身份，并检查 known_hosts。", retryable: false)
        }
        if line.contains("Host key verification failed") {
            return .failure("服务器指纹尚未确认，或你取消了确认。", retryable: false)
        }
        if line.contains("Permission denied") || line.contains("Too many authentication failures") {
            return .failure("SSH 认证失败。请检查用户名、密码或密钥。", retryable: false)
        }
        if line.contains("remote port forwarding failed") || line.contains("remote forward failure for:") {
            return .failure("服务器代理端口被占用，或 SSH 服务禁止端口转发。", retryable: false)
        }
        if line.contains("Bad configuration option") || line.contains("Bad owner or permissions") || line.contains("no matching ") {
            return .failure(line, retryable: false)
        }
        if line.contains("Could not resolve hostname") {
            return .failure("无法解析服务器地址，请检查地址和本机网络。", retryable: true)
        }
        if line.contains("Connection refused") {
            return .failure("SSH 连接被拒绝，请检查服务器端口和防火墙。", retryable: true)
        }
        if line.contains("Operation timed out") || line.contains("Connection timed out") || line.contains("Broken pipe") || line.contains("Timeout, server") || line.contains("Network is unreachable") {
            return .failure("网络连接中断或超时。", retryable: true)
        }
        if line.contains("connect_to ") && line.contains("failed") {
            return .diagnostic("无法连接目标地址；使用本机代理时，请确认代理软件已启动、端口正确。")
        }
        if !line.hasPrefix("debug"), !line.hasPrefix("OpenSSH"), !line.hasPrefix("Authenticated"), !line.contains("permanently added") {
            return .diagnostic(line)
        }
        return nil
    }
}
