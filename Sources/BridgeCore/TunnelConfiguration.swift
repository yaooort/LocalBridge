import Foundation

public enum RouteMode: String, Codable, CaseIterable, Sendable {
    case direct, localProxy
}

public enum LocalProxyProtocol: String, Codable, CaseIterable, Sendable {
    case http, socks5
}

public struct TunnelConfiguration: Codable, Equatable, Sendable {
    public var host = ""
    public var username = "root"
    public var sshPort = "22"
    public var remotePort = "18080"
    public var identityFile = ""
    public var routeMode: RouteMode = .direct
    public var localProxyPort = "7890"
    public var localProxyProtocol: LocalProxyProtocol = .http
    public var autoReconnect = true
    public var connectOnLaunch = false

    public init() {}

    public var proxyURL: String {
        let scheme = routeMode == .localProxy && localProxyProtocol == .http ? "http" : "socks5h"
        return "\(scheme)://127.0.0.1:\(remotePort.trimmingCharacters(in: .whitespacesAndNewlines))"
    }

    public var destination: String {
        username.isEmpty ? host : "\(username)@\(host)"
    }

    public var pythonExample: String {
        """
        import requests

        proxy = "\(proxyURL)"
        response = requests.get(
            "https://httpbin.org/ip",
            proxies={"http": proxy, "https": proxy},
            timeout=30,
        )
        print(response.text)
        """
    }

    public var environmentExample: String {
        """
        export HTTP_PROXY='\(proxyURL)'
        export HTTPS_PROXY='\(proxyURL)'
        python3 your_script.py
        """
    }

    public var curlExample: String {
        let flag = proxyURL.hasPrefix("socks5h") ? "--socks5-hostname 127.0.0.1:\(remotePort)" : "--proxy \(proxyURL)"
        return "curl \(flag) --max-time 20 https://httpbin.org/ip"
    }

    public func validated() throws -> TunnelConfiguration {
        var copy = self
        copy.host = host.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.username = username.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.sshPort = sshPort.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.remotePort = remotePort.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.localProxyPort = localProxyPort.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.identityFile = identityFile.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !copy.host.isEmpty else { throw ConfigurationError("请填写服务器地址或 SSH 别名。") }
        guard copy.host.range(of: #"^[A-Za-z0-9_\[\]:][A-Za-z0-9_.:\[\]-]*$"#, options: .regularExpression) != nil,
              copy.host.count < 256 else {
            throw ConfigurationError("服务器地址应为域名、IP 或 SSH 别名，不要包含用户名或空格。")
        }
        guard copy.username.isEmpty || copy.username.range(of: #"^[A-Za-z0-9_][A-Za-z0-9_.-]*$"#, options: .regularExpression) != nil else {
            throw ConfigurationError("SSH 用户名格式不正确。")
        }
        if !copy.sshPort.isEmpty { try Self.validatePort(copy.sshPort, name: "SSH 端口", minimum: 1) }
        try Self.validatePort(copy.remotePort, name: "服务器代理端口", minimum: 1024)
        if copy.routeMode == .localProxy {
            try Self.validatePort(copy.localProxyPort, name: "本机代理端口", minimum: 1)
        }
        guard !copy.identityFile.contains("\n"), !copy.identityFile.contains("\0") else {
            throw ConfigurationError("密钥路径格式不正确。")
        }
        return copy
    }

    private static func validatePort(_ text: String, name: String, minimum: Int) throws {
        guard text.allSatisfy({ $0.isASCII && $0.isNumber }), let value = Int(text), (minimum...65535).contains(value) else {
            throw ConfigurationError("\(name)需要填写 \(minimum)–65535 之间的整数。")
        }
    }

    public func sshArguments() throws -> [String] {
        let config = try validated()
        var arguments = [
            "-N", "-T", "-v",
            "-o", "ControlMaster=no", "-o", "ControlPath=none", "-o", "ControlPersist=no",
            "-o", "ForkAfterAuthentication=no", "-o", "SessionType=none", "-o", "RemoteCommand=none",
            "-o", "PermitLocalCommand=no",
            "-o", "ExitOnForwardFailure=yes",
            "-o", "ServerAliveInterval=15", "-o", "ServerAliveCountMax=3",
            "-o", "ConnectTimeout=12", "-o", "ConnectionAttempts=1",
            "-o", "StrictHostKeyChecking=ask", "-o", "NumberOfPasswordPrompts=1"
        ]
        if !config.sshPort.isEmpty { arguments += ["-p", config.sshPort] }
        if !config.username.isEmpty { arguments += ["-l", config.username] }
        if !config.identityFile.isEmpty {
            arguments += ["-i", NSString(string: config.identityFile).expandingTildeInPath]
        }
        var forward = "127.0.0.1:\(config.remotePort)"
        if config.routeMode == .localProxy { forward += ":127.0.0.1:\(config.localProxyPort)" }
        arguments += ["-R", forward, config.host]
        return arguments
    }
}

public struct ConfigurationError: LocalizedError, Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}
