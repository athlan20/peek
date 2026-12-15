import AppKit
import Observation
import SwiftUI

/// 结果面板状态：可编辑文本、合并换行切换、复制反馈。
@MainActor
@Observable
final class OCRResultModel {
    var text: String
    var isMerged = false
    var copied = false

    private var originalText: String?
    private var copyFeedbackTask: Task<Void, Never>?

    init(text: String, copied: Bool = false) {
        self.text = text
        if copied { showCopiedFeedback() }
    }

    func load(_ text: String, copied: Bool) {
        copyFeedbackTask?.cancel()
        self.text = text
        self.isMerged = false
        self.originalText = nil
        self.copied = false
        if copied { showCopiedFeedback() }
    }

    func toggleMerge() {
        if isMerged {
            if let originalText { text = originalText }
            originalText = nil
            isMerged = false
        } else {
            originalText = text
            text = TextRecognizer.mergeLineBreaks(text)
            isMerged = true
        }
    }

    func copyToPasteboard() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        showCopiedFeedback()
    }

    private func showCopiedFeedback() {
        copied = true
        copyFeedbackTask?.cancel()
        copyFeedbackTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.4))
            guard !Task.isCancelled else { return }
            self?.copied = false
        }
    }
}

/// 无边框 OCR 结果浮窗：顶部标题栏可拖拽，中间可编辑文本，底部合并换行/复制/关闭。
final class OCRResultPanel: NSPanel {
    var onRequestClose: (() -> Void)?

    init(frame: CGRect, contentView: NSView) {
        super.init(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel, .resizable],
            backing: .buffered,
            defer: false)
        level = .floating
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        isMovableByWindowBackground = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        minSize = CGSize(width: 280, height: 180)
        self.contentView = contentView
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        onRequestClose?()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .command, event.charactersIgnoringModifiers?.lowercased() == "w" {
            onRequestClose?()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

/// 持有唯一的结果面板，新识别复用同一窗口并前置。
@MainActor
final class OCRResultManager {
    static let defaultSize = CGSize(width: 380, height: 260)

    private var panel: OCRResultPanel?
    private var model: OCRResultModel?

    /// 显示识别结果，自动写入剪贴板，并让面板出现在选区/贴图附近。
    func present(text: String, near anchor: CGRect?) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(trimmed, forType: .string)

        if let panel, let model {
            model.load(trimmed, copied: true)
            let size = panel.frame.size
            let frame = Self.fittedFrame(anchor: anchor, preferredSize: size)
            panel.setFrame(frame, display: true)
            panel.invalidateShadow()
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
            focusText(in: panel)
            return
        }

        let model = OCRResultModel(text: trimmed, copied: true)
        let view = OCRResultView(model: model, onClose: { [weak self] in self?.close() })
            .environment(\.locale, LanguageManager.shared.locale)
        let host = NSHostingView(rootView: view)
        let frame = Self.fittedFrame(anchor: anchor, preferredSize: nil)
        let panel = OCRResultPanel(frame: frame, contentView: host)
        panel.onRequestClose = { [weak self] in self?.close() }
        self.model = model
        self.panel = panel
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        focusText(in: panel)
    }

    func close() {
        guard let panel else { return }
        self.panel = nil
        self.model = nil
        panel.onRequestClose = nil
        panel.orderOut(nil)
        panel.close()
    }

    private func focusText(in panel: OCRResultPanel) {
        Task { @MainActor [weak panel] in
            guard let panel, panel.isVisible, let textView = Self.findTextView(in: panel.contentView) else { return }
            panel.makeFirstResponder(textView)
        }
    }

    private static func findTextView(in view: NSView?) -> NSTextView? {
        guard let view else { return nil }
        if let textView = view as? NSTextView { return textView }
        for subview in view.subviews {
            if let found = findTextView(in: subview) { return found }
        }
        return nil
    }

    /// 尽量贴在选区/贴图右侧，放不下时贴下方，并夹在当前屏幕可见区域内。
    static func fittedFrame(anchor: CGRect?, preferredSize: CGSize?) -> CGRect {
        let requested = preferredSize ?? defaultSize
        let screen = anchor.flatMap { anchor in
            NSScreen.screens.first { $0.frame.intersects(anchor) }
        } ?? NSScreen.main ?? NSScreen.screens.first
        guard let screen else { return CGRect(origin: .zero, size: requested) }
        let visible = screen.visibleFrame
        let maxWidth = max(200, visible.width - 16)
        let maxHeight = max(120, visible.height - 16)
        let size = CGSize(
            width: min(requested.width, maxWidth),
            height: min(requested.height, maxHeight))
        let origin = panelOrigin(anchor: anchor, size: size, in: visible)
        return CGRect(origin: origin, size: size)
    }

    static func panelOrigin(anchor: CGRect?, size: CGSize, in bounds: CGRect, gap: CGFloat = 12) -> CGPoint {
        var x: CGFloat
        var y: CGFloat
        if let anchor {
            x = anchor.maxX + gap
            y = anchor.maxY - size.height
            if x + size.width > bounds.maxX - 4 {
                x = anchor.minX
                y = anchor.minY - gap - size.height
            }
        } else {
            x = bounds.midX - size.width / 2
            y = bounds.midY - size.height / 2
        }
        let minX = bounds.minX + 4
        let minY = bounds.minY + 4
        let maxX = max(minX, bounds.maxX - size.width - 4)
        let maxY = max(minY, bounds.maxY - size.height - 4)
        x = min(max(x, minX), maxX)
        y = min(max(y, minY), maxY)
        return CGPoint(x: x, y: y)
    }
}

/// SwiftUI 内容视图。
struct OCRResultView: View {
    let model: OCRResultModel
    var onClose: () -> Void

    private var accent: Color { PanelPalette.networkAccent }

    var body: some View {
        VStack(spacing: 0) {
            header
            divider
            OCRTextViewWrapper(
                text: Binding(
                    get: { model.text },
                    set: { model.text = $0 }),
                onCancel: onClose)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(PanelPalette.cardBackground)
            divider
            footer
        }
        .background(PanelPalette.overlayBackground)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(accent.opacity(0.45), lineWidth: 1)
        }
        .frame(minWidth: 280, minHeight: 180)
    }

    private var divider: some View {
        Rectangle()
            .fill(PanelPalette.divider)
            .frame(height: 1)
    }

    private var header: some View {
        ZStack {
            WindowDragHandle()
            HStack(spacing: 6) {
                Image(systemName: "text.viewfinder")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(accent)
                    .allowsHitTesting(false)
                Text("Recognized Text")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(PanelPalette.textPrimary)
                    .lineLimit(1)
                    .allowsHitTesting(false)
                Text("\(model.text.count) chars")
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(PanelPalette.textMuted)
                    .lineLimit(1)
                    .allowsHitTesting(false)
                Spacer(minLength: 8)
                    .allowsHitTesting(false)
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(PanelPalette.textSecondary)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Close")
            }
            .padding(.horizontal, 12)
        }
        .frame(height: 36)
        .background(PanelPalette.overlayBackground)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            footerButton(model.isMerged ? "Restore Original" : "Merge Line Breaks") {
                model.toggleMerge()
            }
            Spacer(minLength: 4)
            if model.copied {
                HStack(spacing: 4) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .semibold))
                    Text("Copied to Clipboard")
                        .font(.system(size: 11))
                        .lineLimit(1)
                }
                .foregroundStyle(accent)
                .transition(.opacity)
            }
            footerButton("Copy", tint: accent) {
                model.copyToPasteboard()
            }
            footerButton("Close") {
                onClose()
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 38)
        .background(PanelPalette.overlayBackground)
        .animation(.easeOut(duration: 0.15), value: model.copied)
    }

    private func footerButton(
        _ title: LocalizedStringKey,
        tint: Color? = nil,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(tint ?? PanelPalette.textSecondary)
                .padding(.horizontal, 6)
                .frame(height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// 顶部可拖拽标题栏。
private struct WindowDragHandle: NSViewRepresentable {
    func makeNSView(context: Context) -> DragView {
        DragView()
    }

    func updateNSView(_ nsView: DragView, context: Context) {}

    final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
        }
    }
}

/// 可编辑、可滚动文本，支持标准编辑快捷键与 Esc 关闭。
private struct OCRTextViewWrapper: NSViewRepresentable {
    @Binding var text: String
    var onCancel: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = false
        scrollView.scrollerStyle = .overlay

        let textView = OCRTextView()
        textView.delegate = context.coordinator
        textView.onCancel = onCancel
        textView.isEditable = true
        textView.isSelectable = true
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.drawsBackground = false
        textView.textColor = NSColor(PanelPalette.textPrimary)
        textView.insertionPointColor = NSColor(PanelPalette.networkAccent)
        textView.font = .systemFont(ofSize: 13)
        textView.textContainerInset = NSSize(width: 0, height: 2)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        textView.isContinuousSpellCheckingEnabled = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.string = text
        scrollView.documentView = textView
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scrollView.documentView as? OCRTextView else { return }
        textView.onCancel = onCancel
        textView.textColor = NSColor(PanelPalette.textPrimary)
        textView.insertionPointColor = NSColor(PanelPalette.networkAccent)
        if textView.string != text {
            textView.string = text
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: OCRTextViewWrapper

        init(_ parent: OCRTextViewWrapper) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            if parent.text != textView.string {
                parent.text = textView.string
            }
        }
    }
}

/// Esc 交给面板关闭；其他按键保持 NSTextView 标准编辑行为。
private final class OCRTextView: NSTextView {
    var onCancel: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            onCancel?()
            return
        }
        super.keyDown(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }
}
