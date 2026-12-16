import XCTest
@testable import BridgeCore

final class AskPassCredentialTests: XCTestCase {
    func testPasswordOnlyAnswersLoginPasswordPromptOnce() throws {
        let password = "fixture-pässword-仅测试"
        let broker = try AskPassCredentialBroker(password: password)
        defer { broker.stop() }
        XCTAssertNil(AskPassCredentialClient.password(for: "Are you sure you want to continue connecting (yes/no/[fingerprint])?", environment: broker.environment))
        XCTAssertNil(AskPassCredentialClient.password(for: "Enter passphrase for key 'identity':", environment: broker.environment))
        XCTAssertNil(AskPassCredentialClient.password(for: "Verification code:", environment: broker.environment))
        XCTAssertNil(AskPassCredentialClient.password(for: "One-time password:", environment: broker.environment))
        XCTAssertNil(AskPassCredentialClient.password(for: "New password:", environment: broker.environment))
        XCTAssertEqual(AskPassCredentialClient.password(for: "root@fixture's password:", environment: broker.environment), password)
        XCTAssertNil(AskPassCredentialClient.password(for: "Password:", environment: broker.environment))
    }

    func testWrongTokenCannotReadOrConsumePassword() throws {
        let broker = try AskPassCredentialBroker(password: "test-value")
        defer { broker.stop() }
        var environment = broker.environment
        environment[AskPassCredentialBroker.tokenEnvironmentKey] = "incorrect-token"
        XCTAssertNil(AskPassCredentialClient.password(for: "Password:", environment: environment))
        XCTAssertEqual(AskPassCredentialClient.password(for: "Password:", environment: broker.environment), "test-value")
        XCTAssertFalse(broker.environment.values.contains("test-value"))
    }

    func testChannelHasPrivatePermissionsAndIsRemovedOnStop() throws {
        let broker = try AskPassCredentialBroker(password: "test-value")
        let socket = URL(fileURLWithPath: broker.socketPath)
        let directory = socket.deletingLastPathComponent()
        let directoryAttributes = try FileManager.default.attributesOfItem(atPath: directory.path)
        let socketAttributes = try FileManager.default.attributesOfItem(atPath: socket.path)
        XCTAssertEqual((directoryAttributes[.posixPermissions] as? NSNumber)?.intValue, 0o700)
        XCTAssertEqual((socketAttributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        XCTAssertEqual(socketAttributes[.type] as? FileAttributeType, .typeSocket)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), ["auth.sock"])
        broker.stop()
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
        XCTAssertNil(AskPassCredentialClient.password(for: "Password:", environment: broker.environment))
    }

    @MainActor func testSessionPassesPrefilledPasswordToHelperWithoutPuttingItInArgvOrEnvironment() async throws {
        let project = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let helper = project.appendingPathComponent(".build/debug/LocalBridgeAskPass")
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: helper.path))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("LocalBridgeAskPassTest-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let fixture = directory.appendingPathComponent("fake-ssh")
        // This is a test fixture value, never a user's credential. Fail if the transport
        // exposes it in arguments/environment, then ask the actual bundled helper for it.
        let script = """
        #!/bin/sh
        case "$*" in *localbridge-fixture-password*) exit 21;; esac
        case "$(/usr/bin/env)" in *localbridge-fixture-password*) exit 22;; esac
        answer="$("$SSH_ASKPASS" "root@fixture's password:")"
        case "$answer" in localbridge-fixture-password) ;; *) exit 23;; esac
        printf '%s\\n' 'Authenticated to fixture using password.' >&2
        printf '%s\\n' 'debug1: remote forward success for: listen 127.0.0.1:18080, connect socks:0' >&2
        exec /bin/sleep 10
        """
        try (script + "\n").write(to: fixture, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: fixture.path)
        var config = TunnelConfiguration()
        config.host = "fixture"
        let session = SSHSession(configuration: config)
        defer { session.stop() }
        let ready = expectation(description: "Actual askpass helper received the UI password")
        let exited = expectation(description: "SSH fixture exits on stop")
        session.onEvent = { if $0 == .ready { ready.fulfill() } }
        session.onExit = { _ in exited.fulfill() }
        try session.start(configuration: config, askPassURL: helper, password: "localbridge-fixture-password", executableURL: fixture)
        await fulfillment(of: [ready], timeout: 8)
        session.stop()
        await fulfillment(of: [exited], timeout: 4)
    }
}
