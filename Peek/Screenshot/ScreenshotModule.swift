import AppKit
import Foundation

/// 截图功能模块：启用时注册快捷键，停用时注销并结束进行中的截图。
/// 关闭状态下这个类不做任何事，也不碰屏幕录制相关接口。
@MainActor
final class ScreenshotModule: FeatureModule {
    static let shared = ScreenshotModule()
    static let moduleID = "screenshot"

    let id = ScreenshotModule.moduleID
    private let store = SettingsStore()
    private var session: ScreenshotSession?
    private var scrollSession: ScrollCaptureSession?
    private var ocrResults: OCRResultManager?
    /// 贴图归模块管，截图会话结束后仍保留。
    private lazy var pins = PinManager(store: store) { [weak self] text, anchor in
        self?.presentOCR(text, near: anchor)
    }
    private var starting = false

    /// 最近一次注册快捷键是否成功（设置里据此提示被占用）。
    private(set) var hotKeyRegistered = true

    private init() {}

    func enable() {
        HotKeyCenter.shared.onFire = { [weak self] in self?.start() }
        hotKeyRegistered = HotKeyCenter.shared.register(store.screenshotHotKey)
    }

    func disable() {
        session?.close()
        session = nil
        scrollSession?.close()
        scrollSession = nil
        pins.closeAll()
        ocrResults?.close()
        ocrResults = nil
        HotKeyCenter.shared.unregister()
        HotKeyCenter.shared.onFire = nil
    }

    /// 改快捷键。失败时保留旧的并返回 false。
    @discardableResult
    func rebindHotKey(_ combo: KeyCombo) -> Bool {
        guard FeatureModules.shared.isEnabled(id) else {
            store.screenshotHotKey = combo
            return true
        }
        guard HotKeyCenter.shared.register(combo) else {
            hotKeyRegistered = HotKeyCenter.shared.current != nil
            return false
        }
        store.screenshotHotKey = combo
        hotKeyRegistered = true
        return true
    }

    // MARK: - 菜单

    /// 右键菜单里的“截图”项；模块没开时返回 nil。
    func menuItem(target: AnyObject, action: Selector) -> NSMenuItem? {
        guard FeatureModules.shared.isEnabled(id) else { return nil }
        let combo = store.screenshotHotKey
        let item = NSMenuItem(title: L10n.text("Screenshot"), action: action, keyEquivalent: combo.menuKeyEquivalent)
        item.keyEquivalentModifierMask = combo.modifierFlags
        item.target = target
        return item
    }

    // MARK: - 开始截图

    /// 快捷键和菜单共用的入口。再次触发等于退出当前截图。
    func start() {
        guard FeatureModules.shared.isEnabled(id) else { return }
        if let scrollSession {
            scrollSession.close()
            return
        }
        if let session {
            session.close()
            return
        }
        guard !starting else { return }
        guard ScreenCapturePermission.isGranted else {
            showPermissionAlert()
            return
        }
        starting = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { starting = false }
            do {
                let context = try await ScreenCaptureService.captureAll(screens: NSScreen.screens, keeping: pins.windowIDs)
                let windows = ScreenshotWindowList.current()
                let new = ScreenshotSession(context: context, windows: windows, store: store,
                    onPin: { [weak self] image, scale, frame in self?.pins.add(image: image, scale: scale, frame: frame) },
                    onOCR: { [weak self] text, anchor in self?.presentOCR(text, near: anchor) },
                    onScrollCapture: { [weak self] request in self?.startScrollCapture(request) },
                    onClose: { [weak self] in self?.session = nil })
                session = new
                new.start()
            } catch {
                // 有权限标记但抓取失败（授权还没生效、被用户在系统里撤销等），同样给引导。
                showPermissionAlert()
            }
        }
    }

    // MARK: - 文字识别

    private func presentOCR(_ text: String, near anchor: CGRect?) {
        if ocrResults == nil { ocrResults = OCRResultManager() }
        ocrResults?.present(text: text, near: anchor)
    }

    // MARK: - 滚动截图

    private func startScrollCapture(_ request: ScrollCaptureRequest) {
        guard FeatureModules.shared.isEnabled(id), scrollSession == nil else { return }
        let new = ScrollCaptureSession(
            request: request, store: store,
            onPin: { [weak self] image, scale, frame in self?.pins.add(image: image, scale: scale, frame: frame) },
            onStartFailed: { [weak self] in self?.showPermissionAlert() },
            onClose: { [weak self] in self?.scrollSession = nil })
        scrollSession = new
        new.start()
    }

    // MARK: - 权限引导

    /// 从面板或设置里刚打开模块时调用：没授权就弹引导。返回 true 表示已授权、没有弹窗。
    @discardableResult
    func promptForPermissionIfNeeded() -> Bool {
        guard FeatureModules.shared.isEnabled(id) else { return true }
        guard !ScreenCapturePermission.isGranted else { return true }
        showPermissionAlert()
        return false
    }

    private func showPermissionAlert() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = L10n.text("Screen Recording permission needed")
        alert.informativeText = L10n.text(
            "Peek uses Screen Recording only to capture the screenshots you take. Nothing is recorded or uploaded.\n\nTurn on Peek in System Settings → Privacy & Security → Screen Recording, then take the screenshot again. If it still doesn’t work, quit and reopen Peek.")
        alert.addButton(withTitle: L10n.text("Open System Settings"))
        alert.addButton(withTitle: L10n.text("Cancel"))
        if alert.runModal() == .alertFirstButtonReturn {
            ScreenCapturePermission.request()
            ScreenCapturePermission.openSystemSettings()
        }
    }
}
