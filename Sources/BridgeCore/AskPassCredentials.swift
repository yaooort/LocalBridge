import Foundation
import Darwin

/// A single-use, local-only channel from the UI's in-memory password to SSH_ASKPASS.
/// Neither the password nor an encoded copy is placed in argv, the environment, or a file.
public final class AskPassCredentialBroker: @unchecked Sendable {
    public static let socketEnvironmentKey = "LOCALBRIDGE_ASKPASS_SOCKET"
    public static let tokenEnvironmentKey = "LOCALBRIDGE_ASKPASS_TOKEN"
    public let socketPath: String
    public let token: String

    private let directory: URL
    private let listener: Int32
    private let queue = DispatchQueue(label: "local.oort.LocalBridge.credentials")
    private let lock = NSLock()
    private var source: DispatchSourceRead?
    private var password: String?
    private var stopped = false

    public init(password: String) throws {
        directory = URL(fileURLWithPath: "/tmp", isDirectory: true)
            .appendingPathComponent("localbridge-\(UUID().uuidString.prefix(16))", isDirectory: true)
        socketPath = directory.appendingPathComponent("auth.sock").path
        token = UUID().uuidString
        self.password = password
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        listener = socket(AF_UNIX, SOCK_STREAM, 0)
        guard listener >= 0 else {
            try? FileManager.default.removeItem(at: directory)
            throw ConfigurationError("无法创建本机 SSH 认证通道。")
        }
        do {
            var address = try credentialSocketAddress(socketPath)
            let result = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.bind(listener, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
                }
            }
            guard result == 0, chmod(socketPath, 0o600) == 0, Darwin.listen(listener, 4) == 0 else {
                throw ConfigurationError("无法启动本机 SSH 认证通道。")
            }
            _ = fcntl(listener, F_SETFD, FD_CLOEXEC)
            _ = fcntl(listener, F_SETFL, fcntl(listener, F_GETFL) | O_NONBLOCK)
        } catch {
            Darwin.close(listener)
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
        let listenerFD = listener
        let readSource = DispatchSource.makeReadSource(fileDescriptor: listenerFD, queue: queue)
        readSource.setEventHandler { [weak self] in self?.acceptRequests() }
        readSource.setCancelHandler { Darwin.close(listenerFD) }
        source = readSource
        readSource.resume()
    }

    public var environment: [String: String] {
        [Self.socketEnvironmentKey: socketPath, Self.tokenEnvironmentKey: token]
    }

    public func stop() {
        lock.lock()
        guard !stopped else { lock.unlock(); return }
        stopped = true
        password = nil
        lock.unlock()
        source?.cancel()
        try? FileManager.default.removeItem(at: directory)
    }

    deinit { stop() }

    private func acceptRequests() {
        while true {
            let client = Darwin.accept(listener, nil, nil)
            guard client >= 0 else { return }
            defer { Darwin.close(client) }
            configureCredentialSocket(client)
            var peerUID: uid_t = 0
            var peerGID: gid_t = 0
            guard getpeereid(client, &peerUID, &peerGID) == 0, peerUID == getuid(),
                  let data = readCredentialMessage(client),
                  let request = try? JSONDecoder().decode(CredentialRequest.self, from: data) else { continue }
            lock.lock()
            var answer: String?
            if !stopped, request.token == token, Self.isLoginPasswordPrompt(request.prompt) {
                answer = password
                password = nil
            }
            lock.unlock()
            if let response = try? JSONEncoder().encode(CredentialResponse(password: answer)) {
                _ = writeCredentialMessage(response, to: client)
            }
        }
    }

    private static func isLoginPasswordPrompt(_ prompt: String) -> Bool {
        let lower = prompt.lowercased()
        let excluded = ["passphrase", "yes/no", "new password", "retype", "one-time", "one time", "otp", "verification", "token", "security code", "authentication code"]
        return lower.contains("password") && !excluded.contains(where: { lower.contains($0) })
    }
}

public enum AskPassCredentialClient {
    public static func password(for prompt: String, environment: [String: String] = ProcessInfo.processInfo.environment) -> String? {
        guard let path = environment[AskPassCredentialBroker.socketEnvironmentKey],
              let token = environment[AskPassCredentialBroker.tokenEnvironmentKey],
              var address = try? credentialSocketAddress(path) else { return nil }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        defer { Darwin.close(fd) }
        configureCredentialSocket(fd)
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard result == 0,
              let request = try? JSONEncoder().encode(CredentialRequest(token: token, prompt: prompt)),
              writeCredentialMessage(request, to: fd),
              let response = readCredentialMessage(fd),
              let decoded = try? JSONDecoder().decode(CredentialResponse.self, from: response) else { return nil }
        return decoded.password
    }
}

private struct CredentialRequest: Codable { let token: String; let prompt: String }
private struct CredentialResponse: Codable { let password: String? }

private func credentialSocketAddress(_ path: String) throws -> sockaddr_un {
    var address = sockaddr_un()
    let bytes = Array(path.utf8) + [0]
    guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else {
        throw ConfigurationError("本机 SSH 认证通道路径过长。")
    }
    address.sun_family = sa_family_t(AF_UNIX)
    address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
    withUnsafeMutableBytes(of: &address.sun_path) { buffer in buffer.copyBytes(from: bytes) }
    return address
}

private func configureCredentialSocket(_ fd: Int32) {
    let flags = fcntl(fd, F_GETFL)
    if flags >= 0 { _ = fcntl(fd, F_SETFL, flags & ~O_NONBLOCK) }
    var timeout = timeval(tv_sec: 2, tv_usec: 0)
    _ = setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
    _ = setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
    var enabled: Int32 = 1
    _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout<Int32>.size))
    _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
}

private func readCredentialMessage(_ fd: Int32) -> Data? {
    var result = Data()
    var buffer = [UInt8](repeating: 0, count: 1024)
    while result.count < 16 * 1024 {
        let count = Darwin.recv(fd, &buffer, buffer.count, 0)
        if count < 0 && errno == EINTR { continue }
        guard count > 0 else { return nil }
        result.append(contentsOf: buffer.prefix(count))
        if let newline = result.firstIndex(of: 10) { return result[..<newline] }
    }
    return nil
}

private func writeCredentialMessage(_ data: Data, to fd: Int32) -> Bool {
    let message = data + Data([10])
    return message.withUnsafeBytes { buffer in
        guard let base = buffer.baseAddress else { return false }
        var offset = 0
        while offset < buffer.count {
            let sent = Darwin.send(fd, base.advanced(by: offset), buffer.count - offset, 0)
            if sent < 0 && errno == EINTR { continue }
            guard sent > 0 else { return false }
            offset += sent
        }
        return true
    }
}
