import AppKit
import ApplicationServices
import Foundation

/// 找鼠标功能模块：单独双击 ⌘，在指针周围亮一个光圈。
/// 全局监听修饰键需要辅助功能权限：没授权时每秒检查一次，授权后自动生效。行为见 docs/find-cursor.md。
@MainActor
final class FindCursorModule: FeatureModule {
    static let shared = FindCursorModule()
    static let moduleID = "findCursor"

    let id = FindCursorModule.moduleID
    private let overlay = FindCursorOverlay()
    private var detector = DoubleTapDetector()
    private var running = false
    private var globalMonitors: [Any] = []
    private var localMonitors: [Any] = []
    private var pollTimer: Timer?

    private init() {}

    func enable() {
        guard !running else { return }
        running = true
        detector = DoubleTapDetector()
        // Peek 自己的窗口在前台时全局监听收不到，补本地监听（不需要权限）。
        localMonitors.append(NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { [weak self] event in
            let info = Self.info(event)
            MainActor.assumeIsolated { self?.handle(info) }
            return event
        } as Any)
        ensureListening()
    }

    func disable() {
        running = false
        pollTimer?.invalidate()
        pollTimer = nil
        for monitor in globalMonitors + localMonitors { NSEvent.removeMonitor(monitor) }
        globalMonitors.removeAll()
        localMonitors.removeAll()
        overlay.close()
    }

    /// 亮光圈。
    func highlight() {
        overlay.show()
    }

    // MARK: - 权限

    /// 从设置或面板刚打开模块、还没授权时调用。
    func promptForPermissionIfNeeded() {
        guard running, !AccessibilityPermission.isTrusted else { return }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = L10n.text("Accessibility permission needed")
        alert.informativeText = L10n.text(
            "Peek uses Accessibility only to notice when you double-press ⌘. Nothing is recorded or uploaded.\n\nTurn on Peek in System Settings → Privacy & Security → Accessibility. It takes effect right away, no restart needed.")
        alert.addButton(withTitle: L10n.text("Open System Settings"))
        alert.addButton(withTitle: L10n.text("Cancel"))
        if alert.runModal() == .alertFirstButtonReturn { SwitcherModule.openAccessibilitySettings() }
    }

    private func ensureListening() {
        guard running else { return }
        if globalMonitors.isEmpty, AccessibilityPermission.isTrusted {
            if let monitor = NSEvent.addGlobalMonitorForEvents(matching: [.flagsChanged, .keyDown], handler: { [weak self] event in
                let info = Self.info(event)
                MainActor.assumeIsolated { self?.handle(info) }
            }) {
                globalMonitors.append(monitor)
            }
        }
        if !globalMonitors.isEmpty {
            pollTimer?.invalidate()
            pollTimer = nil
        } else if pollTimer == nil {
            pollTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.ensureListening() }
            }
        }
    }

    // MARK: - 事件

    private struct EventInfo: Sendable {
        var isKey: Bool
        var command: Bool
        var others: Bool
        var time: TimeInterval
    }

    private nonisolated static func info(_ event: NSEvent) -> EventInfo {
        let flags = event.modifierFlags
        return EventInfo(
            isKey: event.type == .keyDown,
            command: flags.contains(.command),
            others: !flags.intersection([.control, .option, .shift, .function]).isEmpty,
            time: event.timestamp)
    }

    private func handle(_ info: EventInfo) {
        guard running else { return }
        if info.isKey {
            detector.keyPressed()
        } else if detector.modifiersChanged(command: info.command, others: info.others, time: info.time) {
            highlight()
        }
    }
}
