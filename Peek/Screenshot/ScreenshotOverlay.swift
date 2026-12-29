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

/// 多行就地文字输入框：`Return` 换行（不破坏 IME 组合态），`⌘+Return` / `⌘+Enter` 提交，`Esc` 放弃本次输入。
private final class AnnotationTextView: NSTextView {
    var onCommit: (() -> Void)?
    var onCancel: (() -> Void)?

    private func isCommitKey(_ event: NSEvent) -> Bool {
        guard event.keyCode == 36 || event.keyCode == 76 else { return false }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        return flags.contains(.command) && !flags.contains(.option) && !flags.contains(.control)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if isCommitKey(event) {
            if hasMarkedText() { unmarkText() }
            onCommit?()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if isCommitKey(event) {
            if hasMarkedText() { unmarkText() }
            onCommit?()
            return
        }
        if event.keyCode == 53, !hasMarkedText() {
            onCancel?()
            return
        }
        super.keyDown(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        if hasMarkedText() {
            super.cancelOperation(sender)
            return
        }
        onCancel?()
    }

    override func resetCursorRects() {
        guard let superview else { return }
        let borderRect = frame.insetBy(
            dx: -ScreenshotGeometry.textEditorBorderOutset,
            dy: -ScreenshotGeometry.textEditorBorderOutset)
        let innerInSuperview = borderRect.insetBy(
            dx: ScreenshotGeometry.textEditorBorderHitHalfWidth,
            dy: ScreenshotGeometry.textEditorBorderHitHalfWidth)
        let inner = convert(innerInSuperview, from: superview).intersection(bounds)
        if !inner.isNull, !inner.isEmpty {
            addCursorRect(inner, cursor: .iBeam)
        }
    }

    override func cursorUpdate(with event: NSEvent) {
        guard let superview else { super.cursorUpdate(with: event); return }
        let p = superview.convert(event.locationInWindow, from: nil)
        if ScreenshotGeometry.isOnTextEditorBorder(p, editorFrame: frame) {
            NSCursor.openHand.set()
        } else {
            NSCursor.iBeam.set()
        }
    }
}

/// 遮罩视图：背景是冻结快照（图层内容），上面叠一层透明视图画压暗、选框、标注，再叠工具栏和文字输入框。
final class OverlayView: NSView, NSTextViewDelegate {
    private weak var session: ScreenshotSession?
    private let index: Int
    private let snapshot: ScreenSnapshot
    private let canvas: OverlayCanvas
    private let toolbarHost: NSHostingView<AnyView>
    private let pinHost: NSHostingView<AnyView>
    private let mosaicMenuHost: NSHostingView<AnyView>
    private let tooltipHost: PassthroughHostingView<AnyView>
    private var lastTooltipID: String?
    private var textEditor: AnnotationTextView?
    private let textBorderLayer = CAShapeLayer()
    private var textStyle = AnnotationStyle()
    private var isDraggingTextEditor = false
    private var textDragStartPoint: CGPoint = .zero
    private var textDragStartOrigin: CGPoint = .zero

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
        textBorderLayer.isHidden = true
        textBorderLayer.fillColor = nil
        textBorderLayer.lineWidth = 1
        textBorderLayer.lineDashPattern = [4, 3]
        textBorderLayer.zPosition = 100
        layer?.addSublayer(textBorderLayer)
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
        if textEditor != nil {
            updateTextEditingStyle(session.editor.style)
            updateTextBorderColor()
        }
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

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = superview.map { convert(point, from: $0) } ?? point
        if !isOnToolbar(local),
           let editor = textEditor,
           ScreenshotGeometry.isOnTextEditorBorder(local, editorFrame: editor.frame) {
            return self
        }
        return super.hitTest(point)
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        guard let editor = textEditor else { return }
        let outset = ScreenshotGeometry.textEditorBorderOutset
        let half = ScreenshotGeometry.textEditorBorderHitHalfWidth
        let border = editor.frame.insetBy(dx: -outset, dy: -outset)
        let outer = border.insetBy(dx: -half, dy: -half)
        let inner = border.insetBy(dx: half, dy: half)
        let strips = [
            CGRect(x: outer.minX, y: outer.minY, width: outer.width, height: max(0, inner.minY - outer.minY)),
            CGRect(x: outer.minX, y: inner.maxY, width: outer.width, height: max(0, outer.maxY - inner.maxY)),
            CGRect(x: outer.minX, y: inner.minY, width: max(0, inner.minX - outer.minX), height: max(0, inner.height)),
            CGRect(x: inner.maxX, y: inner.minY, width: max(0, outer.maxX - inner.maxX), height: max(0, inner.height)),
        ]
        for strip in strips where strip.width > 0 && strip.height > 0 {
            addCursorRect(strip, cursor: .openHand)
        }
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        clickOnToolbar = isOnToolbar(p)
        guard !clickOnToolbar else {
            window?.makeFirstResponder(self)
            return
        }
        if let editor = textEditor,
           ScreenshotGeometry.isOnTextEditorBorder(p, editorFrame: editor.frame) {
            isDraggingTextEditor = true
            textDragStartPoint = p
            textDragStartOrigin = editor.frame.origin
            NSCursor.closedHand.set()
            return
        }
        window?.makeFirstResponder(self)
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
        if isDraggingTextEditor, let editor = textEditor {
            let delta = CGVector(dx: p.x - textDragStartPoint.x, dy: p.y - textDragStartPoint.y)
            let initialFrame = CGRect(origin: textDragStartOrigin, size: editor.frame.size)
            let moved = ScreenshotGeometry.moveTextEditor(
                initialFrame, by: delta, within: bounds, margin: Self.textEditorMargin)
            editor.frame.origin = moved.origin
            updateTextBorderPath(for: editor)
            NSCursor.closedHand.set()
            return
        }
        session?.mouseDragged(screen: index, point: p)
        updateCursor(at: p)
    }

    override func mouseUp(with event: NSEvent) {
        if clickOnToolbar {
            clickOnToolbar = false
            return
        }
        if isDraggingTextEditor {
            isDraggingTextEditor = false
            let p = convert(event.locationInWindow, from: nil)
            if let editor = textEditor {
                window?.makeFirstResponder(editor)
                window?.invalidateCursorRects(for: editor)
            }
            window?.invalidateCursorRects(for: self)
            updateCursor(at: p)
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
        if isDraggingTextEditor {
            NSCursor.closedHand.set()
            return
        }
        if let editor = textEditor {
            if ScreenshotGeometry.isOnTextEditorBorder(point, editorFrame: editor.frame) {
                NSCursor.openHand.set()
                return
            }
            if editor.frame.contains(point) {
                NSCursor.iBeam.set()
                return
            }
        }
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

    private static let textEditorMargin: CGFloat = 4
    private static let textEditorMinWidth: CGFloat = 60
    private static let textEditorCaretPadding: CGFloat = 12

    func beginTextEditing(at point: CGPoint, style: AnnotationStyle) {
        endTextEditing(commit: true)
        let font = TextAnnotation.font(for: style.fontSize)
        let paragraphStyle = TextAnnotation.paragraphStyle(for: style.fontSize)
        let attrs = TextAnnotation.textAttributes(fontSize: style.fontSize, color: style.color.nsColor)
        let lineHeight = TextAnnotation.lineHeight(for: style.fontSize)

        let margin = Self.textEditorMargin
        let minWidth = Self.textEditorMinWidth
        let maxOriginX = max(bounds.minX + margin, bounds.maxX - minWidth - margin)
        let maxOriginY = max(bounds.minY + margin, bounds.maxY - lineHeight - margin)
        let origin = CGPoint(
            x: min(max(point.x, bounds.minX + margin), maxOriginX),
            y: min(max(point.y, bounds.minY + margin), maxOriginY))

        let editor = AnnotationTextView(frame: CGRect(origin: origin, size: CGSize(width: minWidth, height: lineHeight)))
        editor.font = font
        editor.defaultParagraphStyle = paragraphStyle
        editor.typingAttributes = attrs
        editor.textColor = style.color.nsColor
        editor.insertionPointColor = style.color.nsColor
        editor.drawsBackground = false
        editor.isRichText = false
        editor.importsGraphics = false
        editor.allowsUndo = true
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.isHorizontallyResizable = false
        editor.isVerticallyResizable = false
        editor.textContainerInset = .zero
        editor.textContainer?.lineFragmentPadding = 0
        editor.textContainer?.widthTracksTextView = false
        editor.textContainer?.heightTracksTextView = false
        editor.textContainer?.containerSize = CGSize(
            width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        editor.delegate = self
        editor.onCommit = { [weak self] in self?.endTextEditing(commit: true) }
        editor.onCancel = { [weak self] in self?.endTextEditing(commit: false) }

        addSubview(editor)
        textEditor = editor
        textStyle = style
        updateTextBorderColor()
        updateTextEditorLayout()
        window?.makeFirstResponder(editor)
    }

    /// 供单元测试检查编辑态输入框属性与尺寸。
    var textEditorForTesting: NSTextView? { textEditor }

    /// 编辑态下同步工具栏最新颜色与字号（不丢焦点、不提前提交，保留选区并兼容 IME 组合态）。
    func updateTextEditingStyle(_ style: AnnotationStyle) {
        guard let editor = textEditor else { return }
        let needsVisualUpdate = textStyle.color != style.color || textStyle.level != style.level
        textStyle = style
        guard needsVisualUpdate else { return }

        let font = TextAnnotation.font(for: style.fontSize)
        let paragraphStyle = TextAnnotation.paragraphStyle(for: style.fontSize)
        let attrs = TextAnnotation.textAttributes(fontSize: style.fontSize, color: style.color.nsColor)

        editor.font = font
        editor.defaultParagraphStyle = paragraphStyle
        editor.textColor = style.color.nsColor
        editor.insertionPointColor = style.color.nsColor
        editor.typingAttributes = attrs

        if let storage = editor.textStorage, storage.length > 0 {
            let selection = editor.selectedRanges
            let hasMarked = editor.hasMarkedText()
            let fullRange = NSRange(location: 0, length: storage.length)
            storage.beginEditing()
            storage.addAttributes(attrs, range: fullRange)
            storage.endEditing()
            if !hasMarked { editor.selectedRanges = selection }
        }

        updateTextEditorLayout()
        window?.makeFirstResponder(editor)
    }

    /// 结束文字输入。`commit` 为真且文字非全空白就交给会话生成标注。
    func endTextEditing(commit: Bool) {
        guard let editor = textEditor else { return }
        textEditor = nil
        isDraggingTextEditor = false
        textBorderLayer.isHidden = true
        let text = editor.string
        let origin = editor.frame.origin
        editor.delegate = nil
        editor.onCommit = nil
        editor.onCancel = nil
        editor.removeFromSuperview()
        window?.invalidateCursorRects(for: self)
        window?.makeFirstResponder(self)
        if commit, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            session?.finishText(text, at: origin, style: textStyle)
        }
    }

    private func updateTextBorderColor() {
        var accentColor = CGColor(srgbRed: 0, green: 0.48, blue: 1, alpha: 1)
        (window?.effectiveAppearance ?? effectiveAppearance).performAsCurrentDrawingAppearance {
            accentColor = NSColor(PanelPalette.networkAccent).cgColor
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        textBorderLayer.strokeColor = accentColor
        CATransaction.commit()
    }

    private func updateTextBorderPath(for editor: AnnotationTextView) {
        let outset = ScreenshotGeometry.textEditorBorderOutset
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        textBorderLayer.isHidden = false
        textBorderLayer.path = CGPath(rect: editor.frame.insetBy(dx: -outset, dy: -outset), transform: nil)
        CATransaction.commit()
    }

    private func updateTextEditorLayout() {
        guard let editor = textEditor else { return }
        let lineHeight = TextAnnotation.lineHeight(for: textStyle.fontSize)
        let measured = TextAnnotation.measureSize(of: editor.string, fontSize: textStyle.fontSize)
        let margin = Self.textEditorMargin
        let minWidth = Self.textEditorMinWidth
        let maxWidth = max(minWidth, bounds.maxX - editor.frame.minX - margin)
        let maxHeight = max(lineHeight, bounds.maxY - editor.frame.minY - margin)
        let width = min(max(minWidth, measured.width + Self.textEditorCaretPadding), maxWidth)
        let height = min(max(lineHeight, measured.height), maxHeight)
        editor.frame.size = CGSize(width: width, height: height)

        updateTextBorderPath(for: editor)
        window?.invalidateCursorRects(for: editor)
        window?.invalidateCursorRects(for: self)
    }

    func textDidChange(_ notification: Notification) {
        updateTextEditorLayout()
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
