import AppKit
import ApplicationServices
import Carbon

final class KeyboardMonitor {
    private let privacyQueue = DispatchQueue(label: "app.xiyan.focus", qos: .userInteractive)
    private let onKey: (KeyStroke) -> Void
    private let onClear: () -> Void
    private let onStatus: (String) -> Void
    private var port: CFMachPort?
    private var source: CFRunLoopSource?
    private var modifierState = ModifierState()
    private var displayedKeys: Set<UInt16> = []
    private var generation: UInt64 = 0
    private var pending = 0
    private var enabled = false
    private var sessionActive = true
    private var lastStatus = ""
    private var privacyBlocked = false

    init(onKey: @escaping (KeyStroke) -> Void, onClear: @escaping () -> Void, onStatus: @escaping (String) -> Void) {
        self.onKey = onKey
        self.onClear = onClear
        self.onStatus = onStatus
    }

    func configure(enabled: Bool, sessionActive: Bool) {
        self.enabled = enabled
        self.sessionActive = sessionActive
        refresh()
    }

    private func publish(_ status: String) {
        guard status != lastStatus else { return }
        lastStatus = status
        onStatus(status)
    }

    func requestPermission() {
        if !CGPreflightListenEventAccess() {
            _ = CGRequestListenEventAccess()
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent") {
                NSWorkspace.shared.open(url)
            }
        } else if !AXIsProcessTrusted() {
            let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
            _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                NSWorkspace.shared.open(url)
            }
        }
        refresh()
    }

    func refresh() {
        guard enabled else {
            stopTap()
            publish("全局按键反馈已关闭")
            return
        }
        guard sessionActive else {
            stopTap()
            publish("系统会话已暂停")
            return
        }
        guard CGPreflightListenEventAccess() else {
            stopTap()
            publish("需要系统「输入监控」权限")
            return
        }
        guard AXIsProcessTrusted() else {
            stopTap()
            publish("需要系统「辅助功能」权限来确认安全输入")
            return
        }
        if port == nil { startTap() }
        guard port != nil else {
            publish("键盘监听未启动，可重新开启或重启应用")
            return
        }
        if Self.secureInput {
            if !privacyBlocked {
                clear()
                privacyBlocked = true
            }
            publish("安全输入期间已暂停")
        } else if !privacyBlocked {
            publish("已开启 · 系统可识别的编辑区域")
            let released = displayedKeys.filter { !CGEventSource.keyState(.combinedSessionState, key: $0) }
            for code in released { forward(code: code, down: false) }
        }
    }

    func clear() {
        generation &+= 1
        modifierState = ModifierState()
        displayedKeys.removeAll(keepingCapacity: true)
        onClear()
    }

    func stopTap() {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let port { CFMachPortInvalidate(port) }
        if port != nil || privacyBlocked { clear() }
        self.source = nil
        self.port = nil
        privacyBlocked = false
    }

    private static var secureInput: Bool { IsSecureEventInputEnabled() }

    private func startTap() {
        let mask = [CGEventType.keyDown, .keyUp, .flagsChanged].reduce(CGEventMask(0)) {
            $0 | (CGEventMask(1) << $1.rawValue)
        }
        let callback: CGEventTapCallBack = { _, type, event, info in
            if let info {
                Unmanaged<KeyboardMonitor>.fromOpaque(info).takeUnretainedValue().receive(type, event)
            }
            return Unmanaged.passUnretained(event)
        }
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
            eventsOfInterest: mask, callback: callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ), let runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else { return }
        port = tap
        source = runLoopSource
        CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        publish("已开启 · 系统可识别的编辑区域")
    }

    private func receive(_ type: CGEventType, _ event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            clear()
            refresh()
            if let port { CGEvent.tapEnable(tap: port, enable: true) }
            return
        }
        guard enabled, sessionActive, !Self.secureInput,
              let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              pid != getpid() else {
            if Self.secureInput { markPrivacyBlocked() }
            return
        }
        let targetPID = event.getIntegerValueField(.eventTargetUnixProcessID)
        if targetPID > 0 && targetPID != Int64(pid) { return }
        guard let code = UInt16(exactly: event.getIntegerValueField(.keyboardEventKeycode)),
              MacKeys.supports(code) else { return }
        if type == .keyDown && event.getIntegerValueField(.keyboardEventAutorepeat) != 0 { return }
        guard pending < 16 else {
            clear()
            return
        }
        let epoch = generation
        let flags = event.flags.rawValue
        pending += 1
        privacyQueue.async { [weak self] in
            let permitted = Self.permitsFocus(pid: pid)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                pending -= 1
                guard generation == epoch, enabled, sessionActive,
                      NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return }
                guard permitted, !Self.secureInput else {
                    markPrivacyBlocked()
                    return
                }
                if privacyBlocked {
                    privacyBlocked = false
                    publish("已开启 · 系统可识别的编辑区域")
                }
                if type == .flagsChanged {
                    guard let down = modifierState.update(code, flags: flags) else { return }
                    forward(code: code, down: down)
                } else {
                    forward(code: code, down: type == .keyDown)
                }
            }
        }
    }

    private func forward(code: UInt16, down: Bool) {
        if down { displayedKeys.insert(code) } else { displayedKeys.remove(code) }
        onKey(KeyStroke(code: code, down: down, source: .desktop))
    }

    private func markPrivacyBlocked() {
        if !privacyBlocked {
            clear()
            privacyBlocked = true
        }
        publish("当前输入区域无法确认安全，反馈已暂停")
    }

    // Inspect only the focus role and subrole. Never request a field value or event text.
    private static func permitsFocus(pid: pid_t) -> Bool {
        guard AXIsProcessTrusted() else { return false }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.12)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return false }
        let focused = unsafeBitCast(value, to: AXUIElement.self)
        var roleValue: CFTypeRef?
        var subroleValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(focused, kAXRoleAttribute as CFString, &roleValue) == .success,
              let role = roleValue as? String,
              ["AXTextArea", "AXTextField", "AXComboBox", "AXSearchField"].contains(role) else { return false }
        let subroleResult = AXUIElementCopyAttributeValue(focused, kAXSubroleAttribute as CFString, &subroleValue)
        switch subroleResult {
        case .noValue, .attributeUnsupported:
            return true
        case .success:
            guard let subrole = subroleValue as? String else { return false }
            let name = subrole.lowercased()
            return !name.contains("secure") && !name.contains("password")
        default:
            return false
        }
    }
}
