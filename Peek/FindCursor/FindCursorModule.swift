import AppKit
import Foundation

/// 找鼠标功能模块：快速左右晃动鼠标，或按快捷键，在指针周围亮一个收缩光圈。
/// 启用时监听鼠标移动（全局监听鼠标事件不需要任何系统授权）并注册快捷键；停用时全部拆掉。
/// 行为见 docs/find-cursor.md。
@MainActor
final class FindCursorModule: FeatureModule {
    static let shared = FindCursorModule()
    static let moduleID = "findCursor"

    let id = FindCursorModule.moduleID
    private let store = SettingsStore()
    private let overlay = FindCursorOverlay()
    private var detector = ShakeDetector()
    private var globalMonitor: Any?
    private var localMonitor: Any?

    /// 最近一次注册快捷键是否成功（设置里据此提示被占用）。
    private(set) var hotKeyRegistered = true

    private init() {}

    func enable() {
        hotKeyRegistered = HotKeyCenter.shared.register(store.findCursorHotKey, for: .findCursor) { [weak self] in
            self?.highlight()
        }
        guard globalMonitor == nil else { return }
        detector.reset()
        // 别的应用在前台时走全局监听；Peek 自己的窗口在前台时全局监听收不到，补一个本地监听。
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] event in
            let time = event.timestamp
            MainActor.assumeIsolated { self?.mouseMoved(time: time) }
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved) { [weak self] event in
            let time = event.timestamp
            MainActor.assumeIsolated { self?.mouseMoved(time: time) }
            return event
        }
    }

    func disable() {
        HotKeyCenter.shared.unregister(.findCursor)
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        globalMonitor = nil
        localMonitor = nil
        overlay.close()
    }

    /// 改快捷键。失败时保留旧的并返回 false。
    @discardableResult
    func rebindHotKey(_ combo: KeyCombo) -> Bool {
        guard FeatureModules.shared.isEnabled(id) else {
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

    /// 快捷键、晃动和设置里的“试一下”共用的入口。
    func highlight() {
        overlay.show()
    }

    private func mouseMoved(time: TimeInterval) {
        if detector.feed(x: NSEvent.mouseLocation.x, time: time) { highlight() }
    }
}
