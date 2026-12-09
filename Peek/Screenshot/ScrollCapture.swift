import AppKit
import CoreMedia
import Observation
import SwiftUI
@preconcurrency import ScreenCaptureKit

// 滚动截图的录制会话：边框窗口、控制面板、SCStream 抓取。行为见 `docs/screenshot.md` 第 13 节，
// 拼接逻辑在 `ScrollStitcher.swift`。

/// 从截图编辑阶段交给滚动截图的参数。
struct ScrollCaptureRequest {
    /// 选区最小边长（点）。
    static let minSize: CGFloat = 40

    let displayID: CGDirectDisplayID
    /// 所在屏幕的 `NSScreen.frame`（Cocoa 坐标，Y 向上）。
    let screenFrame: CGRect
    /// 选区，屏幕本地坐标（点，原点左上）。
    let selection: CGRect
    /// 像素 / 点。
    let scale: CGFloat

    /// 选区在 Cocoa 屏幕坐标里的位置。
    var selectionOnScreen: CGRect {
        CGRect(
            x: screenFrame.minX + selection.minX, y: screenFrame.maxY - selection.maxY,
            width: selection.width, height: selection.height)
    }

    /// 控制面板位置（Cocoa 坐标）：选区右侧，顶端对齐；右边放不下放左侧，再不行放选区内右侧。夹在 `bounds` 内。
    static func panelOrigin(selection: CGRect, size: CGSize, in bounds: CGRect, gap: CGFloat = 12) -> CGPoint {
        var x = selection.maxX + gap
        if x + size.width > bounds.maxX - 4 {
            x = selection.minX - gap - size.width
            if x < bounds.minX + 4 { x = selection.maxX - gap - size.width }
        }
        var y = selection.maxY - size.height
        y = min(max(y, bounds.minY + 4), bounds.maxY - size.height - 4)
        x = min(max(x, bounds.minX + 4), bounds.maxX - size.width - 4)
        return CGPoint(x: x, y: y)
    }

    /// 贴图尺寸：逻辑尺寸超出可见区域 90% 时等比缩小。
    static func pinSize(logical: CGSize, visible: CGSize) -> CGSize {
        let factor = min(1, visible.width * 0.9 / max(logical.width, 1), visible.height * 0.9 / max(logical.height, 1))
        return CGSize(width: (logical.width * factor).rounded(), height: (logical.height * factor).rounded())
    }
}

/// 面板上观察的状态。
@MainActor
@Observable
final class ScrollCaptureModel {
    var height = 0
    var thumbnail: CGImage?
    var grew = false
}

private struct UncheckedBox<T>: @unchecked Sendable {
    let value: T
}

/// 后台串行队列上的拼接：SCStream 的回调直接在这条队列上，不经过主线程。
final class ScrollStitchEngine: @unchecked Sendable {
    let queue = DispatchQueue(label: "cc.yuntianyou.peek.scroll-stitch", qos: .userInitiated)
    private var stitcher: ScrollStitcher
    private var stopped = false
    private var lastUpdate = Date.distantPast
    private let thumbSize: (Int, Int)
    /// 高度和缩略图变了（最多约每 0.25 秒一次）。
    var onUpdate: (@Sendable (Int, CGImage?) -> Void)?
    var onLimit: (@Sendable () -> Void)?

    init(ignoreRight: Int, thumbSize: (Int, Int)) {
        stitcher = ScrollStitcher(ignoreRight: ignoreRight)
        self.thumbSize = thumbSize
    }

    /// 只在 `queue` 上调用。
    func ingest(_ frame: ScrollFrame) {
        guard !stopped else { return }
        let result = stitcher.add(frame)
        switch result {
        case .appended, .first, .limitReached:
            let now = Date()
            let limit: Bool
            if case .limitReached = result { limit = true } else { limit = false }
            if limit || now.timeIntervalSince(lastUpdate) >= 0.25 {
                lastUpdate = now
                onUpdate?(stitcher.height, stitcher.thumbnail(maxWidth: thumbSize.0, maxHeight: thumbSize.1))
            }
            if limit {
                stopped = true
                onLimit?()
            }
        case .duplicate, .skipped:
            break
        }
    }

    /// 停止接收并取出最终图。
    func finish() async -> CGImage? {
        await withCheckedContinuation { continuation in
            queue.async {
                self.stopped = true
                continuation.resume(returning: self.stitcher.makeImage())
            }
        }
    }

    func stop() {
        queue.async { self.stopped = true }
    }
}

/// SCStream 的输出：把每个完整帧复制成 `ScrollFrame` 交给拼接。
private final class ScrollStreamOutput: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    let engine: ScrollStitchEngine
    var onStopped: (@Sendable () -> Void)?

    init(engine: ScrollStitchEngine) { self.engine = engine }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sampleBuffer.isValid,
              let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let raw = attachments.first?[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete,
              let pixels = CMSampleBufferGetImageBuffer(sampleBuffer)
        else { return }
        CVPixelBufferLockBaseAddress(pixels, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixels, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pixels) else { return }
        let w = CVPixelBufferGetWidth(pixels), h = CVPixelBufferGetHeight(pixels)
        let stride = CVPixelBufferGetBytesPerRow(pixels)
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        bytes.withUnsafeMutableBytes { dest in
            for y in 0..<h {
                memcpy(dest.baseAddress! + y * w * 4, base + y * stride, w * 4)
            }
        }
        engine.ingest(ScrollFrame(width: w, height: h, bytes: bytes))
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) { onStopped?() }
}

/// 一次滚动截图。
@MainActor
final class ScrollCaptureSession {
    private let request: ScrollCaptureRequest
    private let store: SettingsStore
    private let onPin: (CGImage, CGFloat, CGRect) -> Void
    private let onStartFailed: () -> Void
    private var onClose: (() -> Void)?

    private let model = ScrollCaptureModel()
    private let engine: ScrollStitchEngine
    private var border: NSPanel?
    private var control: ScrollControlPanel?
    private var stream: SCStream?
    private var output: ScrollStreamOutput?
    private var frozenImage: CGImage?
    private var busy = false
    private var closed = false

    /// 右侧边缘忽略的宽度（点）：浮动滚动条。
    private static let ignoreRightPoints: CGFloat = 16
    private static let panelWidth: CGFloat = 176
    private static let thumbArea = CGSize(width: 156, height: 220)

    init(request: ScrollCaptureRequest, store: SettingsStore, onPin: @escaping (CGImage, CGFloat, CGRect) -> Void,
         onStartFailed: @escaping () -> Void, onClose: @escaping () -> Void) {
        self.request = request
        self.store = store
        self.onPin = onPin
        self.onStartFailed = onStartFailed
        self.onClose = onClose
        let ignore = Int((Self.ignoreRightPoints * request.scale).rounded())
        engine = ScrollStitchEngine(
            ignoreRight: ignore,
            thumbSize: (Int(Self.thumbArea.width * 2), Int(Self.thumbArea.height * 2)))
    }

    // MARK: - 生命周期

    func start() {
        let selection = request.selectionOnScreen
        let border = ScrollBorderPanel(frame: selection.insetBy(dx: -2, dy: -2))
        border.orderFrontRegardless()
        self.border = border

        let view = ScrollControlView(
            model: model, thumbArea: Self.thumbArea,
            actions: ScrollControlActions(
                cancel: { [weak self] in self?.close() },
                save: { [weak self] in self?.save() },
                pin: { [weak self] in self?.pin() },
                done: { [weak self] in self?.done(limitReached: false) }))
            .environment(\.locale, LanguageManager.shared.locale)
        let host = NSHostingView(rootView: view)
        let size = host.fittingSize
        let bounds = (NSScreen.screens.first { $0.frame == request.screenFrame }?.visibleFrame) ?? request.screenFrame
        let origin = ScrollCaptureRequest.panelOrigin(selection: selection, size: size, in: bounds)
        let panel = ScrollControlPanel(frame: CGRect(origin: origin, size: size), host: host)
        panel.onKey = { [weak self] event in self?.handleKey(event) ?? false }
        panel.orderFrontRegardless()
        panel.makeKey()
        control = panel

        engine.onUpdate = { [weak self] height, thumb in
            let box = UncheckedBox(value: thumb)
            Task { @MainActor in self?.apply(height: height, thumbnail: box.value) }
        }
        engine.onLimit = { [weak self] in
            Task { @MainActor in self?.done(limitReached: true) }
        }
        Task { await self.startStream() }
    }

    private func startStream() async {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let display = content.displays.first(where: { $0.displayID == request.displayID }) else {
                throw ScreenCaptureService.CaptureError.noDisplay
            }
            // 排除 Peek 自己的所有窗口（边框、面板、贴图）。
            let own = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
            let filter = SCContentFilter(display: display, excludingApplications: own, exceptingWindows: [])
            let config = SCStreamConfiguration()
            config.sourceRect = request.selection
            config.width = max(1, Int((request.selection.width * request.scale).rounded()))
            config.height = max(1, Int((request.selection.height * request.scale).rounded()))
            config.scalesToFit = false
            config.captureResolution = .best
            config.showsCursor = false
            config.pixelFormat = kCVPixelFormatType_32BGRA
            config.colorSpaceName = CGColorSpace.sRGB
            config.minimumFrameInterval = CMTime(value: 1, timescale: 12)
            config.queueDepth = 5

            let output = ScrollStreamOutput(engine: engine)
            let stream = SCStream(filter: filter, configuration: config, delegate: output)
            try stream.addStreamOutput(output, type: .screen, sampleHandlerQueue: engine.queue)
            try await stream.startCapture()
            if closed {
                try? await stream.stopCapture()
                return
            }
            output.onStopped = { [weak self] in
                Task { @MainActor in self?.streamStopped() }
            }
            self.output = output
            self.stream = stream
        } catch {
            guard !closed else { return }
            close()
            onStartFailed()
        }
    }

    /// 系统中途停掉了抓取（显示器断开等）：保留已拼的内容，当作冻结。
    private func streamStopped() {
        stream = nil
    }

    func close() {
        guard !closed else { return }
        closed = true
        engine.stop()
        engine.onUpdate = nil
        engine.onLimit = nil
        if let stream {
            Task { try? await stream.stopCapture() }
        }
        stream = nil
        output = nil
        control?.orderOut(nil)
        control?.close()
        control = nil
        border?.orderOut(nil)
        border?.close()
        border = nil
        let handler = onClose
        onClose = nil
        handler?()
    }

    private func apply(height: Int, thumbnail: CGImage?) {
        guard !closed, frozenImage == nil else { return }
        model.height = height
        model.thumbnail = thumbnail
        if height > Int((request.selection.height * request.scale).rounded()) { model.grew = true }
    }

    // MARK: - 键盘

    private func handleKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        switch event.keyCode {
        case 53: close(); return true  // Esc
        case 36, 76: done(limitReached: false); return true
        default: break
        }
        if flags.contains(.command) {
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "s": save(); return true
            case "t": pin(); return true
            case "c": done(limitReached: false); return true
            default: break
            }
        }
        return false
    }

    // MARK: - 输出

    /// 停止抓取并取出最终图。保存对话框取消后会冻结在这一张上。
    private func finalImage() async -> CGImage? {
        if let frozenImage { return frozenImage }
        if let stream {
            self.stream = nil
            try? await stream.stopCapture()
        }
        let image = await engine.finish()
        if closed { return nil }
        frozenImage = image
        return image
    }

    private func done(limitReached: Bool) {
        guard !busy, !closed else { return }
        busy = true
        Task {
            defer { busy = false }
            guard let image = await finalImage(),
                  let png = ScreenshotRenderer.pngData(image, scale: request.scale)
            else { return failedToCreate() }
            let toastCenter = CGPoint(x: request.selectionOnScreen.midX, y: request.selectionOnScreen.midY)
            let includeTIFF = image.width * image.height <= 50_000_000
            ScreenshotRenderer.copyToPasteboard(image, png: png, includeTIFF: includeTIFF)
            close()
            ScreenshotToast.show(
                limitReached ? "Reached the height limit. Copied to Clipboard" : "Copied to Clipboard", at: toastCenter)
        }
    }

    private func save() {
        guard !busy, !closed else { return }
        busy = true
        Task {
            defer { busy = false }
            guard let image = await finalImage() else { return failedToCreate() }
            NSApp.activate(ignoringOtherApps: true)
            switch ScreenshotSaver.save(image, scale: request.scale, store: store, runModal: { $0.runModal() }) {
            case .saved: close()
            case .cancelled: control?.makeKey()
            case .failed(let title, let message): present(title: title, message: message)
            }
        }
    }

    private func pin() {
        guard !busy, !closed else { return }
        busy = true
        Task {
            defer { busy = false }
            guard let image = await finalImage() else { return failedToCreate() }
            let scale = request.scale
            let logical = CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
            let selection = request.selectionOnScreen
            let visible = (NSScreen.screens.first { $0.frame == request.screenFrame }?.visibleFrame) ?? request.screenFrame
            let size = ScrollCaptureRequest.pinSize(logical: logical, visible: visible.size)
            var origin = CGPoint(x: selection.minX, y: selection.maxY - size.height)
            origin.x = min(max(origin.x, visible.minX), max(visible.maxX - size.width, visible.minX))
            origin.y = min(max(origin.y, visible.minY), max(visible.maxY - size.height, visible.minY))
            close()
            onPin(image, scale, CGRect(origin: origin, size: size))
        }
    }

    private func failedToCreate() {
        present(title: "Couldn’t take the screenshot", message: "The image could not be created.")
    }

    private func present(title: String.LocalizationValue, message: String.LocalizationValue) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L10n.text(title)
        alert.informativeText = L10n.text(message)
        alert.addButton(withTitle: L10n.text("OK"))
        _ = alert.runModal()
    }
}

// MARK: - 窗口

/// 选区外一圈强调色细边，不接鼠标，用户滚动的是下面的 App。
private final class ScrollBorderPanel: NSPanel {
    init(frame: CGRect) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .floating
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        contentView = BorderView(frame: CGRect(origin: .zero, size: frame.size))
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    private final class BorderView: NSView {
        override func draw(_ dirtyRect: NSRect) {
            let color = NSColor(PanelPalette.networkAccent)
            (window?.effectiveAppearance ?? effectiveAppearance).performAsCurrentDrawingAppearance {
                color.setStroke()
                let path = NSBezierPath(rect: bounds.insetBy(dx: 1, dy: 1))
                path.lineWidth = 2
                path.stroke()
            }
        }
    }
}

/// 控制面板：非激活但可成为 key，所以 Esc 和回车能直接送到这里。
final class ScrollControlPanel: NSPanel {
    var onKey: ((NSEvent) -> Bool)?

    init(frame: CGRect, host: NSView) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .floating
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        contentView = host
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func keyDown(with event: NSEvent) {
        if onKey?(event) != true { super.keyDown(with: event) }
    }
}

// MARK: - 面板界面

struct ScrollControlActions {
    var cancel: () -> Void
    var save: () -> Void
    var pin: () -> Void
    var done: () -> Void
}

struct ScrollControlView: View {
    var model: ScrollCaptureModel
    var thumbArea: CGSize
    var actions: ScrollControlActions

    private var accent: Color { PanelPalette.networkAccent }

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                if let image = model.thumbnail {
                    Image(decorative: image, scale: 2)
                        .resizable()
                        .interpolation(.medium)
                        .scaledToFit()
                } else {
                    Rectangle().fill(PanelPalette.divider.opacity(0.3))
                }
            }
            .frame(width: thumbArea.width, height: thumbArea.height)
            .overlay { Rectangle().strokeBorder(PanelPalette.divider, lineWidth: 0.5) }

            VStack(spacing: 2) {
                Text(verbatim: "\(model.height.formatted()) px")
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundStyle(PanelPalette.textPrimary)
                Text("Scroll the content to capture")
                    .font(.system(size: 11))
                    .foregroundStyle(PanelPalette.textSecondary)
                    .opacity(model.grew ? 0 : 1)
            }

            HStack(spacing: 4) {
                button("xmark", help: "Cancel (Esc)", action: actions.cancel)
                button("square.and.arrow.down", help: "Save (⌘S)", action: actions.save)
                button("pin", help: "Pin to Screen (⌘T)", action: actions.pin)
                button("doc.on.doc", help: "Copy and finish (↩)", tint: accent, action: actions.done)
            }
        }
        .padding(10)
        .frame(width: thumbArea.width + 20)
        .background { RoundedRectangle(cornerRadius: 10, style: .continuous).fill(PanelPalette.overlayBackground) }
        .overlay { RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(accent.opacity(0.5), lineWidth: 1) }
    }

    private func button(
        _ symbol: String, help: LocalizedStringKey, tint: Color? = nil, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .environment(\.locale, Locale(identifier: "en"))
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(tint ?? PanelPalette.textPrimary)
                .frame(width: 36, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}
