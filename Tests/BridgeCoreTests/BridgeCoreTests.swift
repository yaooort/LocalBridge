import XCTest
@testable import BridgeCore

final class ConfigurationTests: XCTestCase {
    func testDynamicProxyIsLoopbackAndPreservesSSHConfigDefaults() throws {
        var config = TunnelConfiguration()
        config.host = "production-alias"
        config.username = ""
        config.sshPort = ""
        let args = try config.sshArguments()
        XCTAssertTrue(args.contains("127.0.0.1:18080"))
        XCTAssertFalse(args.contains("-p"), "A saved SSH alias must retain its own port")
        XCTAssertFalse(args.contains("-l"), "A saved SSH alias must retain its own user")
        XCTAssertTrue(args.contains("ExitOnForwardFailure=yes"))
        XCTAssertTrue(args.contains("ControlPath=none"), "The app must own the lifetime of its child")
        XCTAssertEqual(config.proxyURL, "socks5h://127.0.0.1:18080")
    }

    func testExistingHTTPAndSOCKSProxiesUseMatchingClientScheme() throws {
        var config = TunnelConfiguration()
        config.host = "example.com"
        config.routeMode = .localProxy
        config.localProxyPort = "7890"
        XCTAssertTrue(try config.sshArguments().contains("127.0.0.1:18080:127.0.0.1:7890"))
        XCTAssertEqual(config.proxyURL, "http://127.0.0.1:18080")
        config.localProxyProtocol = .socks5
        XCTAssertEqual(config.proxyURL, "socks5h://127.0.0.1:18080")
    }

    func testRejectsSSHOptionsAndInvalidPortsAsServerInput() {
        for host in ["", "-oProxyCommand=whoami", "user@server", "server name", "server\nother"] {
            var config = TunnelConfiguration()
            config.host = host
            XCTAssertThrowsError(try config.sshArguments(), host)
        }
        for port in ["0", "22", "65536", "18080\n-R", "1.5", "１８０８０"] {
            var config = TunnelConfiguration()
            config.host = "server"
            config.remotePort = port
            XCTAssertThrowsError(try config.sshArguments(), port)
        }
    }

    func testIdentityPathsAreSingleArgumentsAndWhitespaceIsNormalized() throws {
        var config = TunnelConfiguration()
        config.host = " example.com "
        config.username = " deploy "
        config.sshPort = " 2222 "
        config.identityFile = "/Users/example/SSH keys/private key"
        let args = try config.sshArguments()
        XCTAssertTrue(args.contains(config.identityFile))
        XCTAssertEqual(args.last, "example.com")
        XCTAssertTrue(args.contains("2222"))
        XCTAssertTrue(args.contains("deploy"))
    }

    func testConfigurationRoundTripDoesNotContainAuthenticationSecrets() throws {
        var config = TunnelConfiguration()
        config.host = "server"
        let data = try JSONEncoder().encode(config)
        XCTAssertEqual(try JSONDecoder().decode(TunnelConfiguration.self, from: data), config)
        let json = String(decoding: data, as: UTF8.self).lowercased()
        XCTAssertFalse(json.contains("password"))
        XCTAssertFalse(json.contains("passphrase"))
    }
}

final class LogParserTests: XCTestCase {
    func testDoesNotReportReadyBeforeRequestedRemotePortSucceeds() {
        var parser = SSHLogParser(remotePort: "18080")
        XCTAssertEqual(parser.consume(Data("Authenticated to server using publickey.\n".utf8)), [.authenticated])
        XCTAssertEqual(parser.consume(Data("debug1: remote forward success for: listen 127.0.0.1:18081, connect socks:0\n".utf8)), [])
        XCTAssertEqual(parser.consume(Data("debug1: remote forward success for: listen 127.0.0.1:18080, connect socks:0\n".utf8)), [.ready])
    }

    func testHandlesFragmentedReadinessAndUTF8WithoutLosingLines() {
        var parser = SSHLogParser(remotePort: "18080")
        let input = Data("说明\ndebug1: remote forward success for: listen 127.0.0.1:18080, connect socks:0\n".utf8)
        var events: [SSHEvent] = []
        for byte in input { events += parser.consume(Data([byte])) }
        XCTAssertEqual(events, [.diagnostic("说明"), .ready])
    }

    func testDoesNotRetryAuthenticationOrRemotePortFailures() {
        var parser = SSHLogParser(remotePort: "18080")
        for message in ["Permission denied (publickey,password).", "Error: remote port forwarding failed for listen port 18080", "Host key verification failed."] {
            let events = parser.consume(Data((message + "\n").utf8))
            guard case .failure(_, let retryable) = events.first else { return XCTFail("Expected failure for \(message)") }
            XCTAssertFalse(retryable)
        }
    }

    func testNetworkErrorsAreRetryableAndUnterminatedLinesAreFlushed() {
        var parser = SSHLogParser(remotePort: "18080")
        XCTAssertTrue(parser.consume(Data("ssh: connect to host server port 22: Connection refused".utf8)).isEmpty)
        guard case .failure(_, let retryable) = parser.consume(Data(), final: true).first else { return XCTFail("Expected connection failure") }
        XCTAssertTrue(retryable)
    }
}

final class SessionTests: XCTestCase {
    @MainActor func testRunningChildAloneIsNotReportedAsConnectedAndStopEndsIt() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let fixture = directory.appendingPathComponent("fake-ssh")
        try Data("#!/bin/sh\nexec /bin/sleep 10\n".utf8).write(to: fixture)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: fixture.path)
        var config = TunnelConfiguration()
        config.host = "fixture"
        let session = SSHSession(configuration: config)
        let exited = expectation(description: "Owned child exits on stop")
        var events: [SSHEvent] = []
        session.onEvent = { events.append($0) }
        session.onExit = { _ in exited.fulfill() }
        try session.start(configuration: config, askPassURL: nil, executableURL: fixture)
        XCTAssertNotNil(session.processID)
        XCTAssertFalse(events.contains(.ready))
        session.stop()
        await fulfillment(of: [exited], timeout: 4)
        XCTAssertFalse(events.contains(.ready))
    }
}
