import XCTest
import Darwin
@testable import BridgeCore

/// Real loopback SSH + HTTP fixtures: no remote accounts, system SSH configuration, or external sites.
final class SSHIntegrationTests: XCTestCase {
    @MainActor func testDynamicSOCKSActuallyCarriesHTTPRequestAndStopClosesPort() async throws {
        let fixture = try LocalSSHFixture()
        defer { fixture.stop() }
        var config = TunnelConfiguration()
        config.host = "fixture"
        config.username = ""
        config.sshPort = ""
        config.remotePort = String(try unusedPort())
        let session = SSHSession(configuration: config)
        defer { session.stop() }
        let ready = expectation(description: "SSH confirms the requested SOCKS port")
        let exited = expectation(description: "SSH child exits")
        var failure: String?
        session.onEvent = {
            if $0 == .ready { ready.fulfill() }
            if case .failure(let message, _) = $0 { failure = message }
        }
        session.onExit = { _ in exited.fulfill() }
        try session.start(configuration: config, askPassURL: nil, executableURL: fixture.sshWrapper)
        await fulfillment(of: [ready], timeout: 10)
        XCTAssertNil(failure)
        let result = try runFixtureCommand("/usr/bin/curl", ["--silent", "--show-error", "--fail", "--max-time", "5", "--noproxy", "", "--socks5-hostname", "127.0.0.1:\(config.remotePort)", "http://localhost:\(fixture.httpPort)/network-test"])
        XCTAssertEqual(result.trimmingCharacters(in: .whitespacesAndNewlines), "localbridge-fixture-ok")
        session.stop()
        await fulfillment(of: [exited], timeout: 4)
        XCTAssertFalse(isListening(Int(config.remotePort)!))
    }

    @MainActor func testExistingHTTPProxyModeActuallyForwardsHTTPRequest() async throws {
        let fixture = try LocalSSHFixture()
        defer { fixture.stop() }
        var config = TunnelConfiguration()
        config.host = "fixture"
        config.username = ""
        config.sshPort = ""
        config.remotePort = String(try unusedPort())
        config.routeMode = .localProxy
        config.localProxyPort = String(fixture.httpPort)
        let session = SSHSession(configuration: config)
        defer { session.stop() }
        let ready = expectation(description: "HTTP proxy forwarding ready")
        let exited = expectation(description: "HTTP forwarding child exits")
        session.onEvent = { if $0 == .ready { ready.fulfill() } }
        session.onExit = { _ in exited.fulfill() }
        try session.start(configuration: config, askPassURL: nil, executableURL: fixture.sshWrapper)
        await fulfillment(of: [ready], timeout: 10)
        let result = try runFixtureCommand("/usr/bin/curl", ["--silent", "--show-error", "--fail", "--max-time", "5", "--noproxy", "", "--proxy", config.proxyURL, "http://fixture.invalid/network-test"])
        XCTAssertEqual(result.trimmingCharacters(in: .whitespacesAndNewlines), "localbridge-fixture-ok")
        session.stop()
        await fulfillment(of: [exited], timeout: 4)
    }

    @MainActor func testOccupiedRemotePortNeverReportsReady() async throws {
        let fixture = try LocalSSHFixture()
        defer { fixture.stop() }
        let listener = try makeListener(port: 0)
        defer { Darwin.close(listener.fd) }
        var config = TunnelConfiguration()
        config.host = "fixture"
        config.username = ""
        config.sshPort = ""
        config.remotePort = String(listener.port)
        let session = SSHSession(configuration: config)
        defer { session.stop() }
        let exited = expectation(description: "Bind failure exits SSH")
        var events: [SSHEvent] = []
        session.onEvent = { events.append($0) }
        session.onExit = { _ in exited.fulfill() }
        try session.start(configuration: config, askPassURL: nil, executableURL: fixture.sshWrapper)
        await fulfillment(of: [exited], timeout: 10)
        XCTAssertFalse(events.contains(.ready))
        XCTAssertTrue(events.contains { if case .failure(_, retryable: false) = $0 { return true }; return false })
    }
}

private final class LocalSSHFixture {
    let directory: URL
    let sshWrapper: URL
    let httpPort: Int
    private var children: [Process] = []
    private var handles: [FileHandle] = []

    init() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("LocalBridgeFixture-\(UUID().uuidString)")
        sshWrapper = directory.appendingPathComponent("ssh-wrapper")
        httpPort = try unusedPort()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        do {
            let path = directory.path
            let sshPort = try unusedPort()
            _ = try runFixtureCommand("/usr/bin/ssh-keygen", ["-q", "-t", "ed25519", "-N", "", "-f", "\(path)/host"])
            _ = try runFixtureCommand("/usr/bin/ssh-keygen", ["-q", "-t", "ed25519", "-N", "", "-f", "\(path)/identity"])
            try FileManager.default.copyItem(atPath: "\(path)/identity.pub", toPath: "\(path)/authorized_keys")
            let publicHost = try String(contentsOfFile: "\(path)/host.pub")
            try "localbridge-fixture \(publicHost)".write(toFile: "\(path)/known_hosts", atomically: true, encoding: .utf8)
            let serverConfig = """
            Port \(sshPort)
            ListenAddress 127.0.0.1
            HostKey \(path)/host
            AuthorizedKeysFile \(path)/authorized_keys
            PidFile \(path)/pid
            StrictModes no
            PasswordAuthentication no
            KbdInteractiveAuthentication no
            UsePAM no
            AllowTcpForwarding yes
            GatewayPorts no
            LogLevel VERBOSE
            """
            try (serverConfig + "\n").write(toFile: "\(path)/sshd_config", atomically: true, encoding: .utf8)
            let clientConfig = """
            Host fixture
                HostName 127.0.0.1
                Port \(sshPort)
                User \(NSUserName())
                IdentityFile \(path)/identity
                IdentitiesOnly yes
                UserKnownHostsFile \(path)/known_hosts
                GlobalKnownHostsFile /dev/null
                HostKeyAlias localbridge-fixture
                PasswordAuthentication no
                KbdInteractiveAuthentication no
            """
            try (clientConfig + "\n").write(toFile: "\(path)/ssh_config", atomically: true, encoding: .utf8)
            let escaped = "'" + "\(path)/ssh_config".replacingOccurrences(of: "'", with: "'\\''") + "'"
            try "#!/bin/sh\nexec /usr/bin/ssh -F \(escaped) \"$@\"\n".write(to: sshWrapper, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: sshWrapper.path)
            try launch("/usr/sbin/sshd", ["-D", "-e", "-f", "\(path)/sshd_config"], log: "sshd.log")
            let python = """
            from http.server import BaseHTTPRequestHandler, HTTPServer
            class Handler(BaseHTTPRequestHandler):
                def do_GET(self):
                    data = b'localbridge-fixture-ok'
                    self.send_response(200)
                    self.send_header('Content-Length', str(len(data)))
                    self.end_headers()
                    self.wfile.write(data)
                def log_message(self, *args): pass
            HTTPServer(('127.0.0.1', \(httpPort)), Handler).serve_forever()
            """
            try launch("/usr/bin/python3", ["-u", "-c", python], log: "http.log")
            for port in [sshPort, httpPort] {
                let deadline = Date().addingTimeInterval(5)
                while !isListening(port), Date() < deadline { Thread.sleep(forTimeInterval: 0.02) }
                guard isListening(port) else {
                    let log = (try? String(contentsOfFile: "\(path)/sshd.log")) ?? ""
                    throw ConfigurationError("Loopback fixture did not start: \(log)")
                }
            }
        } catch {
            stop()
            throw error
        }
    }

    private func launch(_ command: String, _ arguments: [String], log: String) throws {
        let url = directory.appendingPathComponent(log)
        FileManager.default.createFile(atPath: url.path, contents: nil)
        let handle = try FileHandle(forWritingTo: url)
        handles.append(handle)
        let child = Process()
        child.executableURL = URL(fileURLWithPath: command)
        child.arguments = arguments
        child.standardInput = FileHandle.nullDevice
        child.standardOutput = handle
        child.standardError = handle
        try child.run()
        children.append(child)
    }

    func stop() {
        for child in children where child.isRunning { child.terminate(); child.waitUntilExit() }
        children.removeAll()
        for handle in handles { try? handle.close() }
        handles.removeAll()
        try? FileManager.default.removeItem(at: directory)
    }
}

private func runFixtureCommand(_ executable: String, _ arguments: [String]) throws -> String {
    let child = Process()
    let output = Pipe()
    child.executableURL = URL(fileURLWithPath: executable)
    child.arguments = arguments
    child.standardOutput = output
    child.standardError = output
    child.standardInput = FileHandle.nullDevice
    try child.run()
    let data = output.fileHandleForReading.readDataToEndOfFile()
    child.waitUntilExit()
    let text = String(decoding: data, as: UTF8.self)
    guard child.terminationStatus == 0 else { throw ConfigurationError("Fixture command failed: \(text)") }
    return text
}

private func unusedPort() throws -> Int {
    let listener = try makeListener(port: 0)
    Darwin.close(listener.fd)
    return listener.port
}

private func makeListener(port: Int) throws -> (fd: Int32, port: Int) {
    let fd = socket(AF_INET, SOCK_STREAM, 0)
    guard fd >= 0 else { throw ConfigurationError("socket failed") }
    var address = sockaddr_in()
    address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    address.sin_family = sa_family_t(AF_INET)
    address.sin_port = in_port_t(port).bigEndian
    address.sin_addr.s_addr = inet_addr("127.0.0.1")
    let result = withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
    }
    guard result == 0, Darwin.listen(fd, 8) == 0 else { Darwin.close(fd); throw ConfigurationError("bind failed") }
    var size = socklen_t(MemoryLayout<sockaddr_in>.size)
    _ = withUnsafeMutablePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &size) } }
    return (fd, Int(UInt16(bigEndian: address.sin_port)))
}

private func isListening(_ port: Int) -> Bool {
    let fd = socket(AF_INET, SOCK_STREAM, 0)
    guard fd >= 0 else { return false }
    defer { Darwin.close(fd) }
    var address = sockaddr_in()
    address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    address.sin_family = sa_family_t(AF_INET)
    address.sin_port = in_port_t(port).bigEndian
    address.sin_addr.s_addr = inet_addr("127.0.0.1")
    return withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0 } }
}
