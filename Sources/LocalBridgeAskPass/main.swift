import AppKit
import BridgeCore
import Darwin

let prompt = CommandLine.arguments.dropFirst().joined(separator: " ")
if let password = AskPassCredentialClient.password(for: prompt) {
    FileHandle.standardOutput.write(Data((password + "\n").utf8))
    Darwin.exit(0)
}
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let confirmation = prompt.localizedCaseInsensitiveContains("yes/no") || prompt.localizedCaseInsensitiveContains("Are you sure you want to continue connecting")
let alert = NSAlert()
alert.alertStyle = confirmation ? .warning : .informational
alert.messageText = confirmation ? "确认服务器身份" : "SSH 安全认证"
let destination = ProcessInfo.processInfo.environment["LOCALBRIDGE_DESTINATION"] ?? "服务器"
alert.informativeText = confirmation
    ? "请核对服务器指纹后再继续。\n\n\(prompt)"
    : "连接 \(destination)\n\n\(prompt)\n\n认证内容仅交给 SSH，不保存到磁盘。"
alert.addButton(withTitle: confirmation ? "信任并连接" : "继续连接")
alert.addButton(withTitle: "取消")
var field: NSSecureTextField?
if !confirmation {
    let secure = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 360, height: 28))
    secure.placeholderString = prompt.localizedCaseInsensitiveContains("passphrase") ? "输入密钥口令" : "输入密码或验证码"
    alert.accessoryView = secure
    alert.window.initialFirstResponder = secure
    field = secure
}
let parentPID = getppid()
let parentWatcher = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in
    if getppid() != parentPID || kill(parentPID, 0) != 0 { Darwin.exit(1) }
}
RunLoop.main.add(parentWatcher, forMode: .modalPanel)
app.activate(ignoringOtherApps: true)
let result = alert.runModal()
parentWatcher.invalidate()
guard result == .alertFirstButtonReturn else { Darwin.exit(1) }
let answer = confirmation ? "yes" : (field?.stringValue ?? "")
FileHandle.standardOutput.write(Data((answer + "\n").utf8))
Darwin.exit(0)
