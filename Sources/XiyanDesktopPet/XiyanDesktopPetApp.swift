import AppKit
import SwiftUI

final class FloatingPetPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    private let model = PetModel()
    private var panel: FloatingPetPanel!
    private var settings: NSWindow?
    private var statusItem: NSStatusItem!
    private var keyboard: KeyboardMonitor!
    private var codex: CodexLink.Receiver!
    private var refreshTimer: Timer?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var sessionActive = true

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        keyboard = KeyboardMonitor(
            onKey: { [weak model] in model?.input($0) },
            onClear: { [weak model] in model?.clearDesktopKeys() },
            onStatus: { [weak model] in model?.inputStatus = $0 }
        )
        codex = CodexLink.Receiver { [weak model] in model?.acceptRun($0, $1) }
        model.linkAvailable = codex.start()
        makeWindow()
        makeStatusMenu()
        model.preferencesChanged = { [weak self] in self?.applyPreferences() }
        model.requestInputPermission = { [weak self] in self?.keyboard.requestPermission() }
        model.copyBridgeCommand = { [weak self] in self?.copyCommand() }
        subscribe()
        applyPreferences()
        panel.orderFrontRegardless()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self, model.keyboardEnabled else { return }
            keyboard.refresh()
        }
    }

    private func makeWindow() {
        panel = FloatingPetPanel(contentRect: .init(x: 0, y: 0, width: 248, height: 107),
                                 styleMask: [.borderless, .nonactivatingPanel],
                                 backing: .buffered, defer: false)
        panel.title = "溪言桌宠"
        panel.identifier = NSUserInterfaceItemIdentifier("XiyanPet")
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.isFloatingPanel = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isMovable = false
        panel.isReleasedWhenClosed = false
        let visual = PetView(model: model, interactive: true)
        visual.clampFrame = { [weak self] frame in self?.clamped(frame) ?? frame }
        visual.savePosition = { position in
            UserDefaults.standard.set([position.x, position.y], forKey: "PetPosition")
        }
        panel.contentView = visual
        if let saved = UserDefaults.standard.array(forKey: "PetPosition") as? [Double], saved.count == 2 {
            let frame = NSRect(origin: NSPoint(x: saved[0], y: saved[1]), size: panel.frame.size)
            panel.setFrameOrigin(clamped(frame).origin)
        } else if let screen = NSScreen.main {
            panel.setFrameOrigin(NSPoint(x: screen.visibleFrame.maxX - panel.frame.width - 9,
                                         y: screen.visibleFrame.minY + 4))
        }
    }

    private func clamped(_ frame: NSRect) -> NSRect {
        let center = NSPoint(x: frame.midX, y: frame.midY)
        let screen = NSScreen.screens.first(where: { $0.visibleFrame.contains(center) })
            ?? NSScreen.screens.max(by: {
                $0.visibleFrame.intersection(frame).area < $1.visibleFrame.intersection(frame).area
            }).flatMap { $0.visibleFrame.intersects(frame) ? $0 : nil }
            ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return frame }
        return NSRect(x: min(max(frame.minX, visible.minX), visible.maxX - frame.width),
                      y: min(max(frame.minY, visible.minY), visible.maxY - frame.height),
                      width: frame.width, height: frame.height)
    }

    private func makeStatusMenu() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "keyboard", accessibilityDescription: "溪言桌宠")
        statusItem.button?.toolTip = "溪言桌宠"
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        menuNeedsUpdate(menu)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func item(_ title: String, _ action: Selector, key: String = "") {
            let entry = NSMenuItem(title: title, action: action, keyEquivalent: key)
            entry.target = self
            menu.addItem(entry)
        }
        item(panel.isVisible ? "隐藏桌宠" : "显示桌宠", #selector(toggleVisible))
        item(model.paused ? "恢复反馈" : "暂停反馈", #selector(togglePaused))
        item(model.clickThrough ? "关闭点击穿透" : "开启点击穿透", #selector(toggleClickThrough))
        menu.addItem(.separator())
        item("设置…", #selector(showSettings), key: ",")
        item("播放示例", #selector(playSample))
        menu.addItem(.separator())
        item("退出溪言桌宠", #selector(quit), key: "q")
    }

    @objc private func toggleVisible() {
        if panel.isVisible {
            panel.orderOut(nil)
        } else {
            panel.setFrameOrigin(clamped(panel.frame).origin)
            panel.orderFrontRegardless()
            model.redraw()
        }
    }

    @objc private func togglePaused() { model.paused.toggle() }
    @objc private func toggleClickThrough() { model.clickThrough.toggle() }
    @objc private func quit() { NSApp.terminate(nil) }
    @objc private func playSample() {
        if !panel.isVisible { toggleVisible() }
        if model.paused { model.paused = false }
        model.playDemo()
    }

    @objc private func showSettings() {
        if settings == nil {
            let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 640, height: 492),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                  backing: .buffered, defer: false)
            window.title = "溪言桌宠设置"
            window.identifier = NSUserInterfaceItemIdentifier("XiyanSettings")
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.contentMinSize = NSSize(width: 590, height: 435)
            window.contentView = NSHostingView(rootView: SettingsView(model: model))
            window.center()
            settings = window
        }
        NSApp.activate(ignoringOtherApps: true)
        settings?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) { model.trial(false) }
    func windowDidResignKey(_ notification: Notification) { model.trial(false) }

    private func copyCommand() {
        guard let binary = Bundle.main.executableURL?.path else { return }
        let quoted = "'" + binary.replacingOccurrences(of: "'", with: "'\\''") + "'"
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("set -o pipefail; codex exec --json '检查当前目录的 README' | \(quoted) --codex-bridge",
                                      forType: .string)
    }

    private func applyPreferences() {
        panel.ignoresMouseEvents = model.clickThrough
        keyboard.configure(enabled: model.keyboardEnabled && !model.paused, sessionActive: sessionActive)
    }

    private func subscribe() {
        func observe(_ center: NotificationCenter, _ name: Notification.Name, _ action: @escaping () -> Void) {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { _ in action() }
            observers.append((center, token))
        }
        observe(.default, NSApplication.didChangeScreenParametersNotification) { [weak self] in
            guard let self else { return }
            panel.setFrameOrigin(clamped(panel.frame).origin)
        }
        let workspace = NSWorkspace.shared.notificationCenter
        observe(workspace, NSWorkspace.didActivateApplicationNotification) { [weak self] in
            self?.keyboard.clear()
        }
        observe(workspace, NSWorkspace.accessibilityDisplayOptionsDidChangeNotification) { [weak self] in
            self?.model.redraw()
        }
        for notification in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
                             NSWorkspace.sessionDidResignActiveNotification] {
            observe(workspace, notification) { [weak self] in self?.setSession(active: false) }
        }
        for notification in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification,
                             NSWorkspace.sessionDidBecomeActiveNotification] {
            observe(workspace, notification) { [weak self] in self?.setSession(active: true) }
        }
        observe(DistributedNotificationCenter.default(), .init("com.apple.screenIsLocked")) { [weak self] in
            self?.setSession(active: false)
        }
        observe(DistributedNotificationCenter.default(), .init("com.apple.screenIsUnlocked")) { [weak self] in
            self?.setSession(active: true)
        }
    }

    private func setSession(active: Bool) {
        sessionActive = active
        keyboard.clear()
        applyPreferences()
    }

    func applicationWillTerminate(_ notification: Notification) {
        refreshTimer?.invalidate()
        keyboard?.stopTap()
        codex?.stop()
        for (center, token) in observers { center.removeObserver(token) }
    }
}

private extension NSRect {
    var area: CGFloat { isNull ? 0 : width * height }
}

@main
struct XiyanDesktopPet {
    @MainActor
    static func main() {
        if CommandLine.arguments.dropFirst().first == "--codex-bridge" {
            CodexLink.bridgeStandardInput()
            return
        }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
