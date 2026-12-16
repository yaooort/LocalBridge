import AppKit
import SwiftUI
import Combine
import Carbon

@main enum LocalBridgeMain {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let model: BridgeModel = {
        if CommandLine.arguments.contains("--capture-window") {
            let name = "local.oort.LocalBridge.verification"
            let defaults = UserDefaults(suiteName: name)!
            defaults.removePersistentDomain(forName: name)
            return BridgeModel(defaults: defaults)
        }
        return BridgeModel()
    }()
    private var statusItem: NSStatusItem!
    private var popover: NSPopover!
    private var mainWindow: NSWindow?
    private var subscription: AnyCancellable?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "显示 LocalBridge", action: #selector(showWindow), keyEquivalent: "0").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "退出 LocalBridge", action: #selector(quit), keyEquivalent: "q").target = self
        let appItem = NSMenuItem()
        appItem.submenu = appMenu
        menu.addItem(appItem)
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "复制", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let editItem = NSMenuItem(title: "编辑", action: nil, keyEquivalent: "")
        editItem.submenu = editMenu
        menu.addItem(editItem)
        NSApp.mainMenu = menu

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.target = self
        statusItem.button?.action = #selector(togglePopover)
        statusItem.button?.image = NSImage(systemSymbolName: "arrow.left.arrow.right", accessibilityDescription: "LocalBridge")
        statusItem.button?.image?.isTemplate = true
        statusItem.button?.imagePosition = .imageLeading
        popover = NSPopover()
        popover.behavior = .transient
        popover.contentSize = NSSize(width: 344, height: 292)
        popover.contentViewController = NSHostingController(rootView: MenuPopover(model: model))
        model.onOpenWindow = { [weak self] in self?.showWindow() }
        subscription = model.$state.sink { [weak self] state in self?.updateStatus(state) }
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(willSleep), name: NSWorkspace.willSleepNotification, object: nil)
        workspace.addObserver(self, selector: #selector(didWake), name: NSWorkspace.didWakeNotification, object: nil)

        let isLoginLaunch = NSAppleEventManager.shared().currentAppleEvent?
            .paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        if !isLoginLaunch && !CommandLine.arguments.contains("--background") { showWindow() }
        if model.configuration.connectOnLaunch && model.hasConfiguration { model.connect() }
        if let index = CommandLine.arguments.firstIndex(of: "--capture-window"),
           CommandLine.arguments.indices.contains(index + 1) {
            let path = CommandLine.arguments[index + 1]
            if let tabIndex = CommandLine.arguments.firstIndex(of: "--capture-tab"), CommandLine.arguments.indices.contains(tabIndex + 1) {
                let tab = CommandLine.arguments[tabIndex + 1]
                model.selectedTab = tab == "usage" ? .usage : tab == "logs" ? .logs : .connection
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                self?.captureWindow(to: path)
                NSApp.terminate(nil)
            }
        }
    }

    private func updateStatus(_ state: ConnectionState) {
        let color: NSColor = state == .connected ? .systemGreen : state == .failed ? .systemOrange : .secondaryLabelColor
        let title = NSMutableAttributedString(string: "  ● ", attributes: [.foregroundColor: color, .font: NSFont.systemFont(ofSize: 9)])
        title.append(NSAttributedString(string: state.menuTitle, attributes: [.foregroundColor: NSColor.labelColor, .font: NSFont.systemFont(ofSize: 11, weight: .medium)]))
        statusItem.button?.attributedTitle = title
        statusItem.button?.toolTip = "LocalBridge · \(state.title)"
    }

    @objc func togglePopover() {
        if popover.isShown { popover.performClose(nil) }
        else if let button = statusItem.button {
            model.refreshLoginState()
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        }
    }

    @objc func showWindow() {
        popover?.performClose(nil)
        if mainWindow == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1040, height: 820),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                  backing: .buffered, defer: false)
            window.title = "LocalBridge"
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.backgroundColor = NSColor(red: 0.965, green: 0.969, blue: 0.965, alpha: 1)
            window.minSize = NSSize(width: 900, height: 720)
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.contentView = NSHostingView(rootView: DashboardView(model: model))
            window.center()
            if !CommandLine.arguments.contains("--capture-window") {
                window.setFrameAutosaveName("LocalBridge.MainWindow")
            }
            mainWindow = window
        }
        model.refreshLoginState()
        mainWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func willSleep() { model.willSleep() }
    @objc private func didWake() { model.didWake() }
    private func captureWindow(to path: String) {
        guard let view = mainWindow?.contentView,
              let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        if let data = bitmap.representation(using: .png, properties: [:]) {
            try? data.write(to: URL(fileURLWithPath: path))
        }
    }
    @objc private func quit() { NSApp.terminate(nil) }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { showWindow(); return true }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationWillTerminate(_ notification: Notification) { model.disconnect() }
}
