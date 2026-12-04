import AppKit
import ApplicationServices
import Foundation

/// 找鼠标功能模块：在指针周围亮一个光圈。三种触发方式，行为见 docs/find-cursor.md：
/// - 单独双击一个修饰键（默认 ⌘，可改或关掉）：全局监听修饰键需要辅助功能权限，没授权时每秒检查一次，授权后自动生效；
/// - 组合快捷键（默认 ⌃⌥⌘M，可改）：Carbon 全局快捷键，不需要权限；
/// - 甩鼠标（默认开）：全局监听鼠标移动，不需要权限。
@MainActor
final class FindCursorModule: FeatureModule {
    static let shared = FindCursorModule()
    static let moduleID = "findCursor"

    let id = FindCursorModule.moduleID
    private let overlay = FindCursorOverlay()
    private let store = SettingsStore()
    private var tapDetector = DoubleTapDetector()
    private var shakeDetector = ShakeDetector()
    private var running = false
    private var keyGlobal: Any?
    private var keyLocal: Any?
    private var mouseGlobal: Any?
    private var mouseLocal: Any?
    private var pollTimer: Timer?

    /// 最近一次注册快捷键是否成功（设置里据此提示被占用）。
    private(set) var hotKeyRegistered = true

    private init() {}

    // MARK: - FeatureModule

    func enable() {
        guard !running else { return }
        running = true
        hotKeyRegistered = HotKeyCenter.shared.register(store.findCursorHotKey, for: .findCursor) { [weak self] in
            self?.highlight()
        }
        applyTriggers()
    }

    func disable() {
        running = false
        HotKeyCenter.shared.unregister(.findCursor)
        stopKeyMonitors()
        stopMouseMonitors()
        overlay.close()
    }

    /// 改了双击键或甩鼠标开关后调用，立即生效。
    func applyTriggers() {
        guard running else { return }
        tapDetector = DoubleTapDetector()
        shakeDetector = ShakeDetector()
        if store.findCursorDoubleTap == .off { stopKeyMonitors() } else { startKeyMonitors() }
        if store.findCursorShake { startMouseMonitors() } else { stopMouseMonitors() }
    }

    /// 改快捷键。失败时保留旧的并返回 false。
    @discardableResult
    func rebindHotKey(_ combo: KeyCombo) -> Bool {
        guard running else {
            store.findCursorHotKey = combo
            return true
        }
        guard HotKeyCenter.shared.register(combo, for: .findCursor, onFire: { [weak self] in self?.highlight() })
        else {
            hotKeyRegistered = HotKeyCenter.shared.current(.findCursor) != nil
            return false
        }
        store.findCursorHotKey = combo
        hotKeyRegistered = true
        return true
    }

    /// 亮光圈。
    func highlight() {
        overlay.show(style: store.findCursorStyle)
    }

    // MARK: - 权限

    /// 从设置或面板刚打开模块、还没授权时调用。双击修饰键关掉时不需要权限，不提示。
    func promptForPermissionIfNeeded() {
        guard running, store.findCursorDoubleTap != .off, !AccessibilityPermission.isTrusted else { return }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = L10n.text("Accessibility permission needed")
        alert.informativeText = L10n.text(
            "Peek uses Accessibility only to notice when you double-press a modifier key. Nothing is recorded or uploaded.\n\nTurn on Peek in System Settings → Privacy & Security → Accessibility. It takes effect right away, no restart needed. The shortcut and mouse shake work without it.")
        alert.addButton(withTitle: L10n.text("Open System Settings"))
        alert.addButton(withTitle: L10n.text("Cancel"))
        if alert.runModal() == .alertFirstButtonReturn { SwitcherModule.openAccessibilitySettings() }
    }

    // MARK: - 双击修饰键

    private func startKeyMonitors() {
        if keyLocal == nil {
            // Peek 自己的窗口在前台时全局监听收不到，补本地监听（不需要权限）。
            keyLocal = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { [weak self] event in
                let info = KeyInfo(event)
                MainActor.assumeIsolated { self?.handleKey(info) }
                return event
            }
        }
        ensureGlobalKeyMonitor()
    }

    private func stopKeyMonitors() {
        pollTimer?.invalidate()
        pollTimer = nil
        if let keyGlobal { NSEvent.removeMonitor(keyGlobal) }
        if let keyLocal { NSEvent.removeMonitor(keyLocal) }
        keyGlobal = nil
        keyLocal = nil
    }

    private func ensureGlobalKeyMonitor() {
        guard running, store.findCursorDoubleTap != .off else { return }
        if keyGlobal == nil, AccessibilityPermission.isTrusted {
            keyGlobal = NSEvent.addGlobalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { [weak self] event in
                let info = KeyInfo(event)
                MainActor.assumeIsolated { self?.handleKey(info) }
            }
        }
        if keyGlobal != nil {
            pollTimer?.invalidate()
            pollTimer = nil
        } else if pollTimer == nil {
            pollTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.ensureGlobalKeyMonitor() }
            }
        }
    }

    private struct KeyInfo: Sendable {
        var isKey: Bool
        var flags: UInt
        var time: TimeInterval

        nonisolated init(_ event: NSEvent) {
            isKey = event.type == .keyDown
            flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask).rawValue
            time = event.timestamp
        }
    }

    private func handleKey(_ info: KeyInfo) {
        guard running else { return }
        if info.isKey {
            tapDetector.keyPressed()
            return
        }
        let target = store.findCursorDoubleTap.flag
        guard !target.isEmpty else { return }
        let flags = NSEvent.ModifierFlags(rawValue: info.flags)
        let others = flags.intersection([.command, .option, .control, .shift, .function]).subtracting(target)
        if tapDetector.modifiersChanged(key: flags.contains(target), others: !others.isEmpty, time: info.time) {
            highlight()
        }
    }

    // MARK: - 甩鼠标

    private func startMouseMonitors() {
        guard mouseGlobal == nil else { return }
        mouseGlobal = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] event in
            let time = event.timestamp
            MainActor.assumeIsolated { self?.mouseMoved(time: time) }
        }
        mouseLocal = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved) { [weak self] event in
            let time = event.timestamp
            MainActor.assumeIsolated { self?.mouseMoved(time: time) }
            return event
        }
    }

    private func stopMouseMonitors() {
        if let mouseGlobal { NSEvent.removeMonitor(mouseGlobal) }
        if let mouseLocal { NSEvent.removeMonitor(mouseLocal) }
        mouseGlobal = nil
        mouseLocal = nil
    }

    private func mouseMoved(time: TimeInterval) {
        if shakeDetector.feed(x: NSEvent.mouseLocation.x, time: time) { highlight() }
    }
}
