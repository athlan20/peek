import AppKit
import ApplicationServices
import Foundation

/// 应用切换功能模块：启用时注册应用激活/退出通知并（有权限时）建立事件监听，停用时全部拆掉。
/// 关闭状态下这个类不做任何事，也不碰辅助功能授权接口。行为见 docs/app-switcher.md。
@MainActor
final class SwitcherModule: FeatureModule {
    static let shared = SwitcherModule()
    static let moduleID = "switcher"

    let id = SwitcherModule.moduleID
    private let store = SettingsStore()
    private var tap: SwitcherEventTap?
    private var observers: [NSObjectProtocol] = []
    private var pollTimer: Timer?
    private var mru = MRUList<Int32>()
    private var initialsCache: [String: Character?] = [:]
    private let panel = SwitcherPanel()
    private var running = false

    /// 事件监听是否已经建立（设置页据此区分“已生效”和“等待授权”）。
    var isListening: Bool { tap?.isRunning ?? false }

    private init() {}

    // MARK: - FeatureModule

    func enable() {
        guard !running else { return }
        running = true
        seedMRU()
        let center = NSWorkspace.shared.notificationCenter
        observers.append(center.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { self?.appActivated(app) }
        })
        observers.append(center.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { self?.appTerminated(app) }
        })
        ensureListening()
    }

    func disable() {
        running = false
        let center = NSWorkspace.shared.notificationCenter
        for observer in observers { center.removeObserver(observer) }
        observers.removeAll()
        stopPolling()
        tap?.stop()
        tap = nil
        panel.close()
        mru.removeAll()
        initialsCache.removeAll()
    }

    // MARK: - 设置

    /// 改呼出键，立即生效。
    func setTrigger(_ trigger: SwitcherTrigger) {
        store.switcherTrigger = trigger
        tap?.machine.trigger = trigger
        tap?.machine.reset()
        panel.close()
    }

    // MARK: - 权限

    /// 从设置里刚打开模块、还没授权时调用：说明原因，并给一键打开系统设置的入口。
    func promptForPermissionIfNeeded() {
        guard running, !AccessibilityPermission.isTrusted else { return }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = L10n.text("Accessibility permission needed")
        alert.informativeText = L10n.text(
            "Peek uses Accessibility only to recognize the app switcher shortcut and the keys you press while the switcher is open. Nothing is recorded or uploaded.\n\nTurn on Peek in System Settings → Privacy & Security → Accessibility. It takes effect right away, no restart needed.")
        alert.addButton(withTitle: L10n.text("Open System Settings"))
        alert.addButton(withTitle: L10n.text("Cancel"))
        if alert.runModal() == .alertFirstButtonReturn { Self.openAccessibilitySettings() }
    }

    static func openAccessibilitySettings() {
        AccessibilityPermission.register()
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
        else { return }
        NSWorkspace.shared.open(url)
    }

    /// 有权限就建立监听，否则开始轮询等授权（授权后自动生效，不用重启）。
    private func ensureListening() {
        guard running else { return }
        if tap == nil, AccessibilityPermission.isTrusted {
            let new = SwitcherEventTap(trigger: store.switcherTrigger)
            new.onCommand = { [weak self] command in self?.perform(command) }
            new.onReenabled = { [weak self] in self?.tapReenabled() }
            if new.start() { tap = new }
        }
        if tap?.isRunning == true {
            stopPolling()
        } else if pollTimer == nil {
            pollTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.ensureListening() }
            }
        }
    }

    private func stopPolling() {
        pollTimer?.invalidate()
        pollTimer = nil
    }

    /// 监听被系统禁用又启用：授权被撤销就回到等待；面板还开着而修饰键已松开，按松开处理。
    private func tapReenabled() {
        guard AccessibilityPermission.isTrusted else {
            tap?.stop()
            tap = nil
            panel.close()
            ensureListening()
            return
        }
        guard panel.isVisible, let tap else { return }
        let flags = CGEventSource.flagsState(.combinedSessionState)
        let held = SwitcherEventTap.modifiers(from: flags)
        if !held.contains(tap.machine.trigger.modifier) {
            tap.machine.deactivate()
            perform(.commit)
        }
    }

    // MARK: - 最近使用

    private func seedMRU() {
        let apps = NSWorkspace.shared.runningApplications.filter(Self.isListed)
        let sorted = apps.sorted { ($0.launchDate ?? .distantPast) > ($1.launchDate ?? .distantPast) }
        mru = MRUList(sorted.map(\.processIdentifier))
        if let front = NSWorkspace.shared.frontmostApplication, Self.isListed(front) {
            mru.activated(front.processIdentifier)
        }
    }

    private func appActivated(_ app: NSRunningApplication?) {
        guard let app, Self.isListed(app) else { return }
        mru.activated(app.processIdentifier)
    }

    private func appTerminated(_ app: NSRunningApplication?) {
        guard let app else { return }
        let pid = app.processIdentifier
        mru.remove(pid)
        guard panel.isVisible, let model = panel.model else { return }
        model.selection.remove(id: pid)
        if model.selection.isEmpty {
            tap?.machine.deactivate()
            panel.close()
        }
    }

    /// 只列有 Dock 图标的普通应用。
    private static func isListed(_ app: NSRunningApplication) -> Bool {
        app.activationPolicy == .regular && !app.isTerminated
    }

    // MARK: - 命令

    private func perform(_ command: SwitcherCommand) {
        guard running else { return }
        switch command {
        case .open(let reverse):
            open(reverse: reverse)
        case .next:
            panel.model?.selection.next()
        case .previous:
            panel.model?.selection.previous()
        case .commit:
            commit()
        case .cancel:
            panel.close()
        case .quit:
            quitSelected()
        case .letter(let letter):
            guard let model = panel.model else { return }
            if !model.selection.jump(to: letter) { model.shakeTick += 1 }
        case .expand, .collapse, .windowNext, .windowPrevious, .windowUp:
            break
        }
    }

    private func open(reverse: Bool) {
        let apps = NSWorkspace.shared.runningApplications.filter(Self.isListed)
        let byPID = Dictionary(apps.map { ($0.processIdentifier, $0) }, uniquingKeysWith: { first, _ in first })
        let order = mru.sorted(live: apps.map(\.processIdentifier))
        var entries: [SwitcherEntry] = []
        var icons: [Int32: NSImage] = [:]
        for pid in order {
            guard let app = byPID[pid] else { continue }
            let name = app.localizedName ?? app.bundleIdentifier ?? "?"
            entries.append(SwitcherEntry(id: pid, name: name, letter: firstLetter(of: name, app: app)))
            if let icon = app.icon { icons[pid] = icon }
        }
        guard !entries.isEmpty else {
            tap?.machine.deactivate()
            return
        }
        let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let skipsFirst = entries.first?.id == frontPID
        let selection = SwitcherSelection(entries: entries, reverse: reverse, skipsFirst: skipsFirst)
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }
            ?? NSScreen.main ?? NSScreen.screens[0]
        let model = SwitcherViewModel(
            selection: selection, icons: icons,
            columns: SwitcherPanel.columns(forScreenWidth: screen.frame.width))
        model.onClick = { [weak self] index in self?.click(index) }
        panel.show(model: model, on: screen)
    }

    private func firstLetter(of name: String, app: NSRunningApplication) -> Character? {
        let key = "\(app.bundleIdentifier ?? "")|\(name)"
        if let cached = initialsCache[key] { return cached }
        let letter = PinyinInitials.firstLetter(of: name)
        initialsCache[key] = .some(letter)
        return letter
    }

    private func click(_ index: Int) {
        panel.model?.selection.select(index)
        tap?.machine.deactivate()
        commit()
    }

    private func commit() {
        let target = panel.model?.selection.current
        panel.close()
        guard let target else { return }
        activate(pid: target.id)
    }

    private func quitSelected() {
        guard let entry = panel.model?.selection.current,
              let app = NSRunningApplication(processIdentifier: entry.id),
              Self.canQuit(app)
        else { return }
        app.terminate()
    }

    /// Finder 和 Peek 自己不能退出。
    static func canQuit(_ app: NSRunningApplication) -> Bool {
        app.bundleIdentifier != "com.apple.finder" && app.processIdentifier != ProcessInfo.processInfo.processIdentifier
    }

    // MARK: - 激活

    private func activate(pid: Int32) {
        guard let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated else { return }
        if NSWorkspace.shared.frontmostApplication?.processIdentifier == pid { return }

        let element = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(element, 0.5)
        restoreMinimizedWindowIfNeeded(element)
        app.activate(options: [.activateAllWindows])
        // 辅助功能接口设置前台，不依赖系统的协作式激活，Peek 不是前台时也有效。
        AXUIElementSetAttributeValue(element, kAXFrontmostAttribute as CFString, kCFBooleanTrue)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            guard !app.isTerminated, !app.isActive,
                  let url = app.bundleURL
            else { return }
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            NSWorkspace.shared.openApplication(at: url, configuration: config) { _, _ in }
        }
    }

    /// 所有窗口都最小化了：把第一个还原，保证切过去能看到窗口。
    private func restoreMinimizedWindowIfNeeded(_ element: AXUIElement) {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXWindowsAttribute as CFString, &value) == .success,
              let windows = value as? [AXUIElement], !windows.isEmpty
        else { return }
        func isMinimized(_ window: AXUIElement) -> Bool {
            var flag: CFTypeRef?
            guard AXUIElementCopyAttributeValue(window, kAXMinimizedAttribute as CFString, &flag) == .success
            else { return false }
            return (flag as? Bool) ?? false
        }
        guard windows.allSatisfy(isMinimized) else { return }
        AXUIElementSetAttributeValue(windows[0], kAXMinimizedAttribute as CFString, kCFBooleanFalse)
    }
}
