import Foundation
import Darwin

/// Owns one SSH child. A session never detaches, shares a control master, or runs a shell.
@MainActor public final class SSHSession {
    public var onEvent: ((SSHEvent) -> Void)?
    public var onExit: ((Int32) -> Void)?
    private var process: Process?
    private let output = Pipe()
    private var parser: SSHLogParser
    private var ended = false
    private var outputClosed = false
    private var exitStatus: Int32?
    private var credentialBroker: AskPassCredentialBroker?
    public private(set) var processID: Int32?

    public init(configuration: TunnelConfiguration) {
        parser = SSHLogParser(remotePort: configuration.remotePort)
    }

    public func start(configuration: TunnelConfiguration, askPassURL: URL?, password: String? = nil, executableURL: URL = URL(fileURLWithPath: "/usr/bin/ssh")) throws {
        let child = Process()
        child.executableURL = executableURL
        child.arguments = try configuration.sshArguments()
        if let password, !password.isEmpty {
            guard askPassURL != nil else { throw ConfigurationError("缺少 SSH 密码助手，请运行完整的 LocalBridge.app。") }
            credentialBroker = try AskPassCredentialBroker(password: password)
            child.arguments?.insert(contentsOf: ["-o", "BatchMode=no", "-o", "PreferredAuthentications=password,keyboard-interactive,publickey"], at: 0)
        }
        child.standardInput = FileHandle.nullDevice
        child.standardOutput = FileHandle.nullDevice
        child.standardError = output
        var environment = ProcessInfo.processInfo.environment
        if let askPassURL {
            environment["SSH_ASKPASS"] = askPassURL.path
            environment["SSH_ASKPASS_REQUIRE"] = "force"
            environment["LOCALBRIDGE_DESTINATION"] = configuration.destination
        } else {
            environment["SSH_ASKPASS_REQUIRE"] = "never"
        }
        if let credentialBroker {
            environment.merge(credentialBroker.environment) { _, new in new }
        }
        child.environment = environment
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil }
            DispatchQueue.main.async { [weak self] in
                if data.isEmpty { self?.outputDidClose() }
                else { self?.receive(data) }
            }
        }
        child.terminationHandler = { [weak self] child in
            let status = child.terminationStatus
            DispatchQueue.main.async { [weak self] in
                self?.exitStatus = status
                self?.finishIfPossible()
            }
        }
        process = child
        do {
            try child.run()
            processID = child.processIdentifier
            try? output.fileHandleForWriting.close()
        } catch {
            credentialBroker?.stop()
            credentialBroker = nil
            output.fileHandleForReading.readabilityHandler = nil
            child.terminationHandler = nil
            process = nil
            throw error
        }
    }

    public func stop() {
        credentialBroker?.stop()
        credentialBroker = nil
        guard let process, process.isRunning else { return }
        process.terminate()
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            // Keep the Process alive and check it, so a reused PID is never killed.
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
    }

    private func receive(_ data: Data) {
        guard !ended else { return }
        for event in parser.consume(data) { onEvent?(event) }
    }

    private func outputDidClose() {
        outputClosed = true
        finishIfPossible()
    }

    private func finishIfPossible() {
        // Exit and pipe EOF can arrive in either order. Drain all diagnostics before
        // deciding whether an authentication failure is eligible for reconnect.
        guard !ended, outputClosed, let status = exitStatus else { return }
        for event in parser.consume(Data(), final: true) { onEvent?(event) }
        ended = true
        credentialBroker?.stop()
        credentialBroker = nil
        output.fileHandleForReading.readabilityHandler = nil
        process?.terminationHandler = nil
        process = nil
        onExit?(status)
    }
}
