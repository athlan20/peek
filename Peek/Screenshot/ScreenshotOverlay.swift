import AppKit
import SwiftUI

/// 每块屏幕一个的无边框遮罩窗口，层级高于菜单栏和普通窗口。
final class OverlayPanel: NSPanel {
    init(screen: NSScreen, contentView: NSView) {
        super.init(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        level = .screenSaver
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        acceptsMouseMovedEvents = true
        self.contentView = contentView
        setFrame(screen.frame, display: false)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// 不参与鼠标命中的 SwiftUI 宿主视图，用于承载悬停提示气泡。
private final class PassthroughHostingView<Content: View>: NSHostingView<Content> {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// 遮罩视图：背景是冻结快照（图层内容），上面叠一层透明视图画压暗、选框、标注，再叠工具栏和文字输入框。
final class OverlayView: NSView, NSTextFieldDelegate {
    private weak var session: ScreenshotSession?
    private let index: Int
    private let snapshot: ScreenSnapshot
    private let canvas: OverlayCanvas
    private let toolbarHost: NSHostingView<AnyView>
    private let pinHost: NSHostingView<AnyView>
    private let mosaicMenuHost: NSHostingView<AnyView>
    private let tooltipHost: PassthroughHostingView<AnyView>
    private var lastTooltipID: String?
    private var textField: NSTextField?
    private var textStyle = AnnotationStyle()

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    init(session: ScreenshotSession, index: Int, snapshot: ScreenSnapshot, toolbarActions: ScreenshotToolbarActions) {
        self.session = session
        self.index = index
        self.snapshot = snapshot
        self.canvas = OverlayCanvas(session: session, index: index)
        let locale = LanguageManager.shared.locale
        self.toolbarHost = NSHostingView(
            rootView: AnyView(
                ScreenshotToolbarView(state: session.editor, actions: toolbarActions)
                    .environment(\.locale, locale)))
        self.pinHost = NSHostingView(
            rootView: AnyView(
                PinButtonView(state: session.editor, actions: toolbarActions)
                    .environment(\.locale, locale)))
        self.mosaicMenuHost = NSHostingView(
            rootView: AnyView(
                MosaicModeMenuView(state: session.editor, onSelect: toolbarActions.setMosaicMode)
                    .environment(\.locale, locale)))
        self.tooltipHost = PassthroughHostingView(rootView: AnyView(EmptyView()))
        super.init(frame: .zero)
        wantsLayer = true
        layer?.contents = snapshot.image
        layer?.contentsGravity = .resize
        layer?.magnificationFilter = .nearest
        layer?.contentsScale = snapshot.scale
        addSubview(canvas)
        toolbarHost.isHidden = true
        toolbarHost.frame = CGRect(origin: .zero, size: ScreenshotToolbarView.size)
        addSubview(toolbarHost)
        pinHost.isHidden = true
        pinHost.frame = CGRect(origin: .zero, size: PinButtonView.size)
        addSubview(pinHost)
        mosaicMenuHost.isHidden = true
        mosaicMenuHost.frame = CGRect(origin: .zero, size: MosaicModeMenuView.size)
        addSubview(mosaicMenuHost)
        tooltipHost.isHidden = true
        tooltipHost.alphaValue = 0
        addSubview(tooltipHost)
        addTrackingArea(
            NSTrackingArea(
                rect: .zero, options: [.activeAlways, .mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .inVisibleRect],
                owner: self, userInfo: nil))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layout() {
        super.layout()
        canvas.frame = bounds
    }

    /// 会话状态变了：重画并调整工具栏。
    func sessionDidChange() {
        canvas.needsDisplay = true
        guard let session else { return }
        let show = session.isEditing && session.selectionScreen == index
        toolbarHost.isHidden = !show
        pinHost.isHidden = !show
        if show, let selection = session.selection {
            let origin = ScreenshotGeometry.toolbarOrigin(
                selection: selection, size: ScreenshotToolbarView.size, in: bounds)
            toolbarHost.frame = CGRect(origin: origin, size: ScreenshotToolbarView.size)
            pinHost.frame = CGRect(
                origin: ScreenshotGeometry.pinButtonOrigin(selection: selection, in: bounds), size: PinButtonView.size)
        }
        let showMosaicMenu = show && session.editor.isMosaicMenuOpen
        mosaicMenuHost.isHidden = !showMosaicMenu
        if showMosaicMenu {
            let anchor = ScreenshotToolbarView.mosaicAnchorRect.offsetBy(
                dx: toolbarHost.frame.minX, dy: toolbarHost.frame.minY)
            let menuOrigin = ScreenshotGeometry.popoverOrigin(
                anchor: anchor, size: MosaicModeMenuView.size, in: bounds)
            mosaicMenuHost.frame = CGRect(origin: menuOrigin, size: MosaicModeMenuView.size)
        }
        updateTooltip(show: show && !showMosaicMenu, tip: session.editor.tooltip)
        window?.invalidateCursorRects(for: self)
        updateCursor(at: window.map { convert($0.mouseLocationOutsideOfEventStream, from: nil) })
    }

    private func updateTooltip(show: Bool, tip: ScreenshotToolbarTooltip?) {
        guard show, let tip else {
            lastTooltipID = nil
            tooltipHost.isHidden = true
            tooltipHost.alphaValue = 0
            return
        }
        let tipKey = "\(tip.id)|\(tip.text)"
        let needsFade = tooltipHost.isHidden
        if lastTooltipID != tipKey {
            lastTooltipID = tipKey
            tooltipHost.rootView = AnyView(
                PanelTooltipBubble(text: Text(tip.text))
                    .environment(\.locale, LanguageManager.shared.locale))
        }
        tooltipHost.isHidden = false
        tooltipHost.layoutSubtreeIfNeeded()
        let size = tooltipHost.fittingSize
        if size.width > 0, size.height > 0 {
            let hostOrigin = tip.source == .toolbar ? toolbarHost.frame.origin : pinHost.frame.origin
            let anchor = tip.anchorInHost.offsetBy(dx: hostOrigin.x, dy: hostOrigin.y)
            let origin = ScreenshotGeometry.tooltipOrigin(anchor: anchor, size: size, in: bounds)
            tooltipHost.frame = CGRect(origin: origin, size: size)
        }
        if needsFade {
            tooltipHost.alphaValue = 0
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.12
                tooltipHost.animator().alphaValue = 1
            }
        } else {
            tooltipHost.alphaValue = 1
        }
    }

    // MARK: - 鼠标和键盘

    override func mouseMoved(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        session?.mouseMoved(screen: index, point: p)
        updateCursor(at: p)
    }

    override func cursorUpdate(with event: NSEvent) {
        updateCursor(at: convert(event.locationInWindow, from: nil))
    }

    /// 这次按下落在工具栏上（按钮间隙、内边距）：整次点击都不交给会话，
    /// 否则会被当成“选区外单击”，清掉选区和所有标注。
    private var clickOnToolbar = false

    private func isOnToolbar(_ point: CGPoint) -> Bool {
        (!toolbarHost.isHidden && toolbarHost.frame.contains(point))
            || (!pinHost.isHidden && pinHost.frame.contains(point))
            || (!mosaicMenuHost.isHidden && mosaicMenuHost.frame.contains(point))
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let p = convert(event.locationInWindow, from: nil)
        clickOnToolbar = isOnToolbar(p)
        guard !clickOnToolbar else { return }
        // 下拉菜单展开时，点菜单外任意位置先收起菜单，不误触选区重置或绘制。
        if session?.editor.isMosaicMenuOpen == true {
            clickOnToolbar = true
            session?.closeMosaicMenu()
            return
        }
        session?.mouseDown(screen: index, point: p, clickCount: event.clickCount)
    }

    override func mouseDragged(with event: NSEvent) {
        guard !clickOnToolbar else { return }
        let p = convert(event.locationInWindow, from: nil)
        session?.mouseDragged(screen: index, point: p)
        updateCursor(at: p)
    }

    override func mouseUp(with event: NSEvent) {
        if clickOnToolbar {
            clickOnToolbar = false
            return
        }
        session?.mouseUp(screen: index, point: convert(event.locationInWindow, from: nil))
    }

    override func rightMouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        guard !isOnToolbar(p) else { return }
        session?.rightMouseDown(screen: index, point: p)
    }

    override func keyDown(with event: NSEvent) {
        if session?.handleKey(event) != true { super.keyDown(with: event) }
    }

    override func cancelOperation(_ sender: Any?) { session?.close() }

    private func updateCursor(at point: CGPoint?) {
        guard let session, let point else { return }
        guard let sel = session.selection, session.selectionScreen == index, session.isEditing else {
            NSCursor.crosshair.set()
            return
        }
        if session.editor.tool != nil {
            (sel.contains(point) ? NSCursor.crosshair : NSCursor.arrow).set()
            return
        }
        if !session.isLocked, let handle = ScreenshotGeometry.handle(at: point, in: sel) {
            switch handle {
            case .left, .right: NSCursor.resizeLeftRight.set()
            case .top, .bottom: NSCursor.resizeUpDown.set()
            default: NSCursor.crosshair.set()
            }
        } else if sel.contains(point) {
            (session.isLocked ? NSCursor.arrow : NSCursor.openHand).set()
        } else {
            NSCursor.arrow.set()
        }
    }

    // MARK: - 文字输入

    func beginTextEditing(at point: CGPoint, style: AnnotationStyle) {
        endTextEditing(commit: true)
        let font = NSFont.systemFont(ofSize: style.fontSize, weight: .semibold)
        let field = NSTextField(frame: CGRect(x: point.x, y: point.y, width: 160, height: ceil(font.boundingRectForFont.height)))
        field.font = font
        field.textColor = style.color.nsColor
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.delegate = self
        addSubview(field)
        textField = field
        textStyle = style
        window?.makeFirstResponder(field)
    }

    /// 结束文字输入。`commit` 为真且文字非空就交给会话生成标注。
    func endTextEditing(commit: Bool) {
        guard let field = textField else { return }
        textField = nil
        let text = field.stringValue
        // 输入框内文字相对输入框左边有 2 点的内边距，标注里补上，让位置和输入时一致。
        let origin = CGPoint(x: field.frame.minX + 2, y: field.frame.minY)
        field.delegate = nil
        field.removeFromSuperview()
        window?.makeFirstResponder(self)
        if commit { session?.finishText(text, at: origin, style: textStyle) }
    }

    func controlTextDidChange(_ obj: Notification) {
        guard let field = textField else { return }
        let width = (field.stringValue as NSString).size(withAttributes: [.font: field.font as Any]).width
        field.frame.size.width = max(60, ceil(width) + 16)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.insertNewline(_:)) {
            endTextEditing(commit: true)
            return true
        }
        if selector == #selector(NSResponder.cancelOperation(_:)) {
            endTextEditing(commit: false)
            return true
        }
        return false
    }
}

/// 透明画布：压暗、选框、控制点、尺寸标签和标注。
final class OverlayCanvas: NSView {
    private weak var session: ScreenshotSession?
    private let index: Int

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    init(session: ScreenshotSession, index: Int) {
        self.session = session
        self.index = index
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private var accent: NSColor { NSColor(PanelPalette.networkAccent) }

    override func draw(_ dirtyRect: NSRect) {
        guard let session, let ctx = NSGraphicsContext.current?.cgContext else { return }
        let accentColor = withAppearance { accent.cgColor }
        let highlight = session.highlight(forScreen: index)
        let isSelection = session.selection != nil && session.selectionScreen == index

        // 压暗，高亮区域镂空。
        ctx.setFillColor(CGColor(gray: 0, alpha: 0.4))
        ctx.addRect(bounds)
        if let highlight { ctx.addRect(highlight) }
        ctx.fillPath(using: .evenOdd)

        guard let highlight else { return }

        if isSelection {
            drawSelectionContent(session: session, ctx: ctx, selection: highlight)
        } else {
            // 悬停：只画较粗的边，窗口内容保持原样，不着色。
            ctx.setStrokeColor(accentColor)
            ctx.setLineWidth(2)
            ctx.stroke(highlight.insetBy(dx: 1, dy: 1))
        }

        // 细边框。
        if isSelection {
            ctx.setStrokeColor(accentColor)
            ctx.setLineWidth(1)
            ctx.stroke(highlight.insetBy(dx: -0.5, dy: -0.5))
            if session.isEditing, !session.isLocked { drawHandles(ctx: ctx, rect: highlight, color: accentColor) }
        }
        drawSizeLabel(ctx: ctx, rect: highlight)
    }

    private func drawSelectionContent(session: ScreenshotSession, ctx: CGContext, selection: CGRect) {
        ctx.saveGState()
        ctx.clip(to: selection)
        if let windowImage = session.windowImage {
            drawImageUpright(windowImage, in: selection, ctx: ctx)
        }
        if let base = session.currentBase() {
            ctx.translateBy(x: selection.minX, y: selection.minY)
            for item in session.displayItems { item.draw(in: ctx, base: base) }
            if let id = session.selectedID, let item = session.displayItems.first(where: { $0.id == id }) {
                let box = item.bounds.insetBy(dx: -3, dy: -3)
                ctx.setStrokeColor(withAppearance { accent.cgColor })
                ctx.setLineWidth(1)
                ctx.setLineDash(phase: 0, lengths: [4, 3])
                ctx.stroke(box)
            }
        }
        ctx.restoreGState()
    }

    private func drawHandles(ctx: CGContext, rect: CGRect, color: CGColor) {
        ctx.setFillColor(color)
        for handle in ScreenshotGeometry.Handle.allCases {
            let p = handle.position(in: rect)
            ctx.fill(CGRect(x: p.x - 3, y: p.y - 3, width: 6, height: 6))
        }
    }

    private func drawSizeLabel(ctx: CGContext, rect: CGRect) {
        let text = "\(Int(rect.width.rounded())) × \(Int(rect.height.rounded()))" as NSString
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium),
            .foregroundColor: NSColor.white,
        ]
        let size = text.size(withAttributes: attrs)
        let box = CGSize(width: ceil(size.width) + 12, height: ceil(size.height) + 4)
        var origin = CGPoint(x: rect.minX, y: rect.minY - box.height - 4)
        if origin.y < 2 { origin.y = rect.minY + 4; origin.x = rect.minX + 4 }
        origin.x = min(max(origin.x, 2), max(bounds.maxX - box.width - 2, 2))
        let labelRect = CGRect(origin: origin, size: box)
        ctx.setFillColor(CGColor(gray: 0, alpha: 0.65))
        ctx.addPath(CGPath(roundedRect: labelRect, cornerWidth: 4, cornerHeight: 4, transform: nil))
        ctx.fillPath()
        text.draw(at: CGPoint(x: labelRect.minX + 6, y: labelRect.minY + 2), withAttributes: attrs)
    }

    /// 在视图当前外观下解析动态颜色。
    private func withAppearance<T>(_ body: () -> T) -> T {
        var result: T?
        (window?.effectiveAppearance ?? effectiveAppearance).performAsCurrentDrawingAppearance { result = body() }
        return result!
    }
}
