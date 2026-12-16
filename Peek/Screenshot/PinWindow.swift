import AppKit
import SwiftUI

// 贴图（Pin）：把截图钉在屏幕上当参考图。行为见 `docs/screenshot.md` 第 12 节。

/// 编辑界面里的贴图按钮：圆形，配色和工具栏一致，悬停时图标用强调色。
struct PinButtonView: View {
    static let size = CGSize(width: ScreenshotGeometry.pinButtonDiameter, height: ScreenshotGeometry.pinButtonDiameter)

    var state: ScreenshotEditorState
    var actions: ScreenshotToolbarActions
    @State private var hovering = false

    var body: some View {
        ScreenshotTooltipButton(
            id: "action.pin",
            help: "Pin to Screen (⌘T)",
            source: .pin,
            suppressed: state.isMosaicMenuOpen,
            onShow: actions.showTooltip,
            onHide: actions.hideTooltip,
            action: actions.pin
        ) {
            Image(systemName: "pin")
                .environment(\.locale, Locale(identifier: "en"))
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(hovering ? PanelPalette.networkAccent : PanelPalette.textPrimary)
                .frame(width: Self.size.width, height: Self.size.height)
                .background { Circle().fill(PanelPalette.overlayBackground) }
                .overlay { Circle().strokeBorder(PanelPalette.networkAccent.opacity(0.5), lineWidth: 1) }
                .contentShape(Circle())
        }
        .onHover { hovering = $0 }
        .coordinateSpace(name: ScreenshotToolbarTooltip.coordinateSpace)
    }
}

/// 贴图管理器：由截图模块持有，截图会话结束后贴图仍然保留。
@MainActor
final class PinManager {
    private var panels: [PinPanel] = []
    private let store: SettingsStore
    private let onRecognizeText: (String, CGRect?) -> Void

    init(store: SettingsStore, onRecognizeText: @escaping (String, CGRect?) -> Void = { _, _ in }) {
        self.store = store
        self.onRecognizeText = onRecognizeText
    }

    /// 贴图窗口的 ID。再次截图时不排除这些窗口，让贴图出现在新快照里。
    var windowIDs: Set<CGWindowID> { Set(panels.map { CGWindowID($0.windowNumber) }) }

    /// 在 `frame`（屏幕坐标）处以原大小开一张贴图，放在最前。
    func add(image: CGImage, scale: CGFloat, frame: CGRect) {
        let panel = PinPanel(frame: frame)
        let view = PinView(image: image, scale: scale, baseSize: frame.size, store: store, manager: self)
        panel.contentView = view
        panels.append(panel)
        panel.orderFrontRegardless()
    }

    fileprivate func remove(_ panel: PinPanel) {
        panels.removeAll { $0 === panel }
        panel.orderOut(nil)
        panel.close()
    }

    func closeAll() {
        for panel in panels { remove(panel) }
    }

    func presentOCR(_ text: String, anchor: CGRect?) {
        onRecognizeText(text, anchor)
    }
}

/// 贴图窗口：无边框、非激活、可成为 key，浮在所有桌面空间上。
final class PinPanel: NSPanel {
    init(frame: CGRect) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .floating
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// 贴图内容：图片、拖动、缩放、透明度、右键菜单和快捷键。
final class PinView: NSView {
    static let zoomRange: ClosedRange<CGFloat> = 0.1...5

    private let image: CGImage
    private let scale: CGFloat
    private let baseSize: CGSize
    private let store: SettingsStore
    private weak var manager: PinManager?
    private var zoom: CGFloat = 1
    private var dragStart: (mouse: CGPoint, origin: CGPoint)?
    private let hud = NSTextField(labelWithString: "")
    private var hudHide: DispatchWorkItem?
    private var ocrTask: Task<Void, Never>?

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    init(image: CGImage, scale: CGFloat, baseSize: CGSize, store: SettingsStore, manager: PinManager) {
        self.image = image
        self.scale = scale
        self.baseSize = baseSize
        self.store = store
        self.manager = manager
        super.init(frame: CGRect(origin: .zero, size: baseSize))
        wantsLayer = true
        layer?.contents = image
        layer?.contentsGravity = .resize
        layer?.contentsScale = scale
        layer?.magnificationFilter = .linear
        layer?.minificationFilter = .trilinear

        hud.font = .systemFont(ofSize: 13, weight: .medium)
        hud.textColor = .white
        hud.alignment = .center
        hud.wantsLayer = true
        hud.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.6).cgColor
        hud.layer?.cornerRadius = 6
        hud.alphaValue = 0
        addSubview(hud)
        // 贴图窗口不一定是 key，用 activeAlways 的追踪区域保证悬停时也能换光标。
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.activeAlways, .cursorUpdate, .mouseEnteredAndExited, .inVisibleRect],
            owner: self, userInfo: nil))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layout() {
        super.layout()
        let size = CGSize(width: max(hud.fittingSize.width + 16, 52), height: 24)
        hud.frame = CGRect(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2,
                           width: size.width, height: size.height)
    }

    // MARK: - 鼠标

    /// 悬停是张开的手，按住拖动时是握紧的手，提示可以拖动。
    private var hoverCursor: NSCursor { dragStart == nil ? .openHand : .closedHand }

    override func cursorUpdate(with event: NSEvent) { hoverCursor.set() }
    override func mouseEntered(with event: NSEvent) { hoverCursor.set() }
    override func mouseExited(with event: NSEvent) { if dragStart == nil { NSCursor.arrow.set() } }

    override func mouseDown(with event: NSEvent) {
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(self)
        if event.clickCount >= 2 {
            closePin()
            return
        }
        if let window { dragStart = (NSEvent.mouseLocation, window.frame.origin) }
        NSCursor.closedHand.set()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = dragStart, let window else { return }
        NSCursor.closedHand.set()
        let mouse = NSEvent.mouseLocation
        window.setFrameOrigin(CGPoint(x: start.origin.x + mouse.x - start.mouse.x,
                                      y: start.origin.y + mouse.y - start.mouse.y))
    }

    override func mouseUp(with event: NSEvent) {
        dragStart = nil
        let inside = window.map { $0.frame.contains(NSEvent.mouseLocation) } ?? false
        (inside ? NSCursor.openHand : NSCursor.arrow).set()
    }

    override func scrollWheel(with event: NSEvent) {
        let rate: CGFloat = event.hasPreciseScrollingDeltas ? 0.01 : 0.05
        setZoom(zoom * exp(event.scrollingDeltaY * rate), anchor: NSEvent.mouseLocation)
    }

    override func magnify(with event: NSEvent) {
        setZoom(zoom * (1 + event.magnification), anchor: NSEvent.mouseLocation)
    }

    // MARK: - 缩放和透明度

    /// 缩放窗口，让 `anchor`（屏幕坐标）下的图像点保持不动。
    private func setZoom(_ value: CGFloat, anchor: CGPoint) {
        guard let window else { return }
        let new = min(max(value, Self.zoomRange.lowerBound), Self.zoomRange.upperBound)
        let f = window.frame
        let u = (anchor.x - f.minX) / max(f.width, 1)
        let v = (anchor.y - f.minY) / max(f.height, 1)
        let size = CGSize(width: baseSize.width * new, height: baseSize.height * new)
        window.setFrame(CGRect(x: anchor.x - u * size.width, y: anchor.y - v * size.height,
                               width: size.width, height: size.height), display: true)
        zoom = new
        showHUD()
    }

    /// 键盘和菜单缩放：鼠标在贴图上就以鼠标为中心，否则以窗口中心。
    private func setZoomAroundPointer(_ value: CGFloat) {
        guard let window else { return }
        let mouse = NSEvent.mouseLocation
        let anchor = window.frame.contains(mouse) ? mouse : CGPoint(x: window.frame.midX, y: window.frame.midY)
        setZoom(value, anchor: anchor)
    }

    private func showHUD() {
        hud.stringValue = "\(Int((zoom * 100).rounded()))%"
        needsLayout = true
        layoutSubtreeIfNeeded()
        hudHide?.cancel()
        hud.alphaValue = 1
        let work = DispatchWorkItem { [weak self] in
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.25
                self?.hud.animator().alphaValue = 0
            }
        }
        hudHide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
    }

    private func setOpacity(_ value: CGFloat) {
        window?.alphaValue = min(max(value, 0.1), 1)
    }

    // MARK: - 动作

    private func closePin() {
        hudHide?.cancel()
        NSCursor.arrow.set()
        guard let panel = window as? PinPanel else { return }
        manager?.remove(panel)
    }

    @objc private func copyImage() {
        guard let png = ScreenshotRenderer.pngData(image, scale: scale) else { return }
        ScreenshotRenderer.copyToPasteboard(image, png: png)
        if let f = window?.frame {
            ScreenshotToast.show("Copied to Clipboard", at: CGPoint(x: f.midX, y: f.midY))
        }
    }

    @objc private func recognizeText() {
        guard ocrTask == nil else { return }
        let image = image
        ocrTask = Task { [weak self] in
            let text = await TextRecognizer.recognize(cgImage: image)
            guard !Task.isCancelled, let self else { return }
            self.ocrTask = nil
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            let anchor = self.window?.frame
            let center = anchor.map { CGPoint(x: $0.midX, y: $0.midY) }
            if trimmed.isEmpty {
                if let center { ScreenshotToast.show("No text found", at: center) }
            } else {
                self.manager?.presentOCR(trimmed, anchor: anchor)
            }
        }
    }

    @objc private func saveAs() {
        NSApp.activate(ignoringOtherApps: true)
        let result = ScreenshotSaver.save(image, scale: scale, store: store) { $0.runModal() }
        guard case .failed(let title, let message) = result else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L10n.text(title)
        alert.informativeText = L10n.text(message)
        alert.addButton(withTitle: L10n.text("OK"))
        alert.runModal()
    }

    @objc private func zoomFromMenu(_ sender: NSMenuItem) {
        guard let window else { return }
        setZoom(CGFloat(sender.tag) / 100, anchor: CGPoint(x: window.frame.midX, y: window.frame.midY))
    }

    @objc private func opacityFromMenu(_ sender: NSMenuItem) { setOpacity(CGFloat(sender.tag) / 100) }
    @objc private func closeFromMenu() { closePin() }
    @objc private func closeAllFromMenu() { manager?.closeAll() }

    // MARK: - 右键菜单

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        func item(_ title: String.LocalizationValue, _ action: Selector, tag: Int = 0) -> NSMenuItem {
            let i = NSMenuItem(title: L10n.text(title), action: action, keyEquivalent: "")
            i.target = self
            i.tag = tag
            return i
        }
        menu.addItem(item("Copy", #selector(copyImage)))
        menu.addItem(item("Save As…", #selector(saveAs)))
        menu.addItem(item("Recognize Text", #selector(recognizeText)))
        menu.addItem(.separator())

        let zoomMenu = NSMenu()
        for percent in [100, 50, 200] {
            let i = NSMenuItem(title: "\(percent)%", action: #selector(zoomFromMenu), keyEquivalent: "")
            i.target = self
            i.tag = percent
            zoomMenu.addItem(i)
        }
        let zoomItem = NSMenuItem(title: L10n.text("Zoom"), action: nil, keyEquivalent: "")
        zoomItem.submenu = zoomMenu
        menu.addItem(zoomItem)

        let opacityMenu = NSMenu()
        let current = Int(((window?.alphaValue ?? 1) * 100).rounded())
        for percent in [100, 80, 60, 40] {
            let i = NSMenuItem(title: "\(percent)%", action: #selector(opacityFromMenu), keyEquivalent: "")
            i.target = self
            i.tag = percent
            i.state = percent == current ? .on : .off
            opacityMenu.addItem(i)
        }
        let opacityItem = NSMenuItem(title: L10n.text("Opacity"), action: nil, keyEquivalent: "")
        opacityItem.submenu = opacityMenu
        menu.addItem(opacityItem)

        menu.addItem(.separator())
        menu.addItem(item("Close", #selector(closeFromMenu)))
        menu.addItem(item("Close All Pins", #selector(closeAllFromMenu)))
        return menu
    }

    // MARK: - 键盘

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard flags.contains(.command), !flags.contains(.option), !flags.contains(.control) else { return false }
        switch event.charactersIgnoringModifiers?.lowercased() ?? "" {
        case "c": copyImage()
        case "w": closePin()
        case "0": setZoomAroundPointer(1)
        case "=", "+": setZoomAroundPointer(zoom + 0.1)
        case "-": setZoomAroundPointer(zoom - 0.1)
        default: return false
        }
        return true
    }

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if event.keyCode == 53 {
            closePin()
        } else if flags.isDisjoint(with: [.command, .control, .option]),
                  let digit = event.charactersIgnoringModifiers?.first.flatMap({ Int(String($0)) }) {
            setOpacity(digit == 0 ? 1 : CGFloat(digit) / 10)
        } else {
            super.keyDown(with: event)
        }
    }

    override func cancelOperation(_ sender: Any?) { closePin() }
}
