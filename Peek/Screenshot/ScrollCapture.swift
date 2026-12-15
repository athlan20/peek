import AppKit
import CoreMedia
import Observation
import SwiftUI
@preconcurrency import ScreenCaptureKit

// 滚动截图的录制会话：边框窗口、控制面板、SCStream 抓取。行为见 `docs/screenshot.md` 第 13 节，
// 拼接逻辑在 `ScrollStitcher.swift`。

/// 边框交互动作：拖动边/角缩放或拖动边框整体移动。
enum ScrollBorderAction: Equatable {
    case move
    case resize(ScreenshotGeometry.Handle)
}

/// 构成空心边框的四条边。
enum ScrollBorderEdge: CaseIterable {
    case top, bottom, left, right
}

/// 边框命中几何（纯计算，便于单元测试）。
enum ScrollBorderHit {
    /// 向选区外侧延伸的热区宽度（点）。
    static let outer: CGFloat = 8
    /// 向选区内侧借用的热区宽度（点），确保选区贴屏幕边缘时仍可抓到边框。
    static let inner: CGFloat = 2
    /// 边框条总厚度（点）。
    static var thickness: CGFloat { outer + inner }
    /// 四角缩放命中延伸（从选区角向内延伸的点数）。
    static let cornerSpan: CGFloat = 10
    /// 四边中点缩放命中的半宽（点）。
    static let midSpan: CGFloat = 12

    /// 给定边框条的本地坐标和边长度，判断落在角点、边中点还是移动区域。
    static func action(for edge: ScrollBorderEdge, along pos: CGFloat, length: CGFloat) -> ScrollBorderAction {
        switch edge {
        case .top, .bottom:
            let cornerLimit = min(outer + cornerSpan, length / 3)
            if pos <= cornerLimit {
                return .resize(edge == .top ? .topLeft : .bottomLeft)
            }
            if pos >= length - cornerLimit {
                return .resize(edge == .top ? .topRight : .bottomRight)
            }
            let mid = length / 2
            let span = min(midSpan, max(0, (length - 2 * cornerLimit) / 2))
            if abs(pos - mid) <= span {
                return .resize(edge == .top ? .top : .bottom)
            }
            return .move
        case .left, .right:
            let mid = length / 2
            let span = min(midSpan, length / 3)
            if abs(pos - mid) <= span {
                return .resize(edge == .left ? .left : .right)
            }
            return .move
        }
    }
}

/// 从截图编辑阶段交给滚动截图的参数。
struct ScrollCaptureRequest {
    /// 选区最小边长（点）。
    static let minSize: CGFloat = 40

    let displayID: CGDirectDisplayID
    /// 所在屏幕的 `NSScreen.frame`（Cocoa 坐标，Y 向上）。
    let screenFrame: CGRect
    /// 选区，屏幕本地坐标（点，原点左上）。
    var selection: CGRect
    /// 像素 / 点。
    let scale: CGFloat

    /// 选区在 Cocoa 屏幕坐标里的位置。
    var selectionOnScreen: CGRect {
        CGRect(
            x: screenFrame.minX + selection.minX, y: screenFrame.maxY - selection.maxY,
            width: selection.width, height: selection.height)
    }

    /// Cocoa 全局屏幕坐标 → 当前屏幕本地坐标（原点左上，Y 向下）。
    func localPoint(fromScreen point: CGPoint) -> CGPoint {
        CGPoint(x: point.x - screenFrame.minX, y: screenFrame.maxY - point.y)
    }

    /// 拖动边框/控制点后的新选区（屏幕本地坐标，限制在屏幕内且对齐像素网格、不小于 `minSize`）。
    static func adjustedSelection(
        from initial: CGRect, action: ScrollBorderAction, start: CGPoint, current: CGPoint,
        in screenBounds: CGRect, scale: CGFloat
    ) -> CGRect {
        let raw: CGRect
        switch action {
        case .move:
            let delta = CGVector(dx: current.x - start.x, dy: current.y - start.y)
            raw = ScreenshotGeometry.move(initial, by: delta, within: screenBounds)
        case .resize(let handle):
            let clamped = CGPoint(
                x: min(max(current.x, screenBounds.minX), screenBounds.maxX),
                y: min(max(current.y, screenBounds.minY), screenBounds.maxY))
            var resized = ScreenshotGeometry.resize(initial, handle: handle, to: clamped, minSize: minSize)
            if resized.maxX > screenBounds.maxX { resized.origin.x = max(screenBounds.minX, screenBounds.maxX - resized.width) }
            if resized.maxY > screenBounds.maxY { resized.origin.y = max(screenBounds.minY, screenBounds.maxY - resized.height) }
            if resized.minX < screenBounds.minX { resized.origin.x = screenBounds.minX }
            if resized.minY < screenBounds.minY { resized.origin.y = screenBounds.minY }
            raw = ScreenshotGeometry.clamp(resized, to: screenBounds)
        }
        var aligned = ScreenshotGeometry.pixelAligned(raw, scale: scale)
        if aligned.width < minSize { aligned.size.width = min(minSize, screenBounds.width) }
        if aligned.height < minSize { aligned.size.height = min(minSize, screenBounds.height) }
        return aligned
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
    private let ignoreRight: Int
    private var stitcher: ScrollStitcher
    private var stopped = false
    private var paused = false
    private var lastUpdate = Date.distantPast
    private let thumbSize: (Int, Int)
    /// 高度和缩略图变了（最多约每 0.25 秒一次）。
    var onUpdate: (@Sendable (Int, CGImage?) -> Void)?
    var onLimit: (@Sendable () -> Void)?

    init(ignoreRight: Int, thumbSize: (Int, Int)) {
        self.ignoreRight = ignoreRight
        stitcher = ScrollStitcher(ignoreRight: ignoreRight)
        self.thumbSize = thumbSize
    }

    /// 只在 `queue` 上调用。
    func ingest(_ frame: ScrollFrame) {
        guard !stopped, !paused else { return }
        let result = stitcher.add(frame)
        switch result {
        case .appended, .prepended, .first, .limitReached:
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

    func setPaused(_ value: Bool) {
        queue.async { self.paused = value }
    }

    /// 选区变化后清空已拼内容，准备按新选区重新录制。
    func reset(paused: Bool) {
        queue.async {
            self.stitcher = ScrollStitcher(ignoreRight: self.ignoreRight)
            self.stopped = false
            self.paused = paused
            self.lastUpdate = .distantPast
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
    private var request: ScrollCaptureRequest
    private let store: SettingsStore
    private let onPin: (CGImage, CGFloat, CGRect) -> Void
    private let onStartFailed: () -> Void
    private var onClose: (() -> Void)?

    private let model = ScrollCaptureModel()
    private let engine: ScrollStitchEngine
    private var border: ScrollBorderFrame?
    private var control: ScrollControlPanel?
    private var stream: SCStream?
    private var output: ScrollStreamOutput?
    private var frozenImage: CGImage?
    private var busy = false
    private var closed = false
    private var configRevision = 0

    // 拖拽调整选区状态。
    private var dragAction: ScrollBorderAction?
    private var dragStartSelection: CGRect = .zero
    private var dragStartPoint: CGPoint = .zero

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
        let border = ScrollBorderFrame(
            selection: selection,
            onDragBegan: { [weak self] action, globalPoint in
                self?.beginSelectionDrag(action: action, globalPoint: globalPoint)
            },
            onDragChanged: { [weak self] globalPoint in
                self?.updateSelectionDrag(globalPoint: globalPoint)
            },
            onDragEnded: { [weak self] in
                self?.endSelectionDrag()
            })
        border.show()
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
        let bounds = screenVisibleBounds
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

    private var screenVisibleBounds: CGRect {
        (NSScreen.screens.first { $0.frame == request.screenFrame }?.visibleFrame) ?? request.screenFrame
    }

    private func makeStreamConfiguration() -> SCStreamConfiguration {
        let config = SCStreamConfiguration()
        config.sourceRect = request.selection
        config.width = max(1, Int((request.selection.width * request.scale).rounded()))
        config.height = max(1, Int((request.selection.height * request.scale).rounded()))
        config.scalesToFit = false
        config.captureResolution = .best
        config.showsCursor = false
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.colorSpaceName = CGColorSpace.sRGB
        config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        config.queueDepth = 5
        return config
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
            let config = makeStreamConfiguration()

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

    // MARK: - 选区调整

    private func beginSelectionDrag(action: ScrollBorderAction, globalPoint: CGPoint) {
        guard !closed, !busy, frozenImage == nil else { return }
        dragAction = action
        dragStartSelection = request.selection
        dragStartPoint = request.localPoint(fromScreen: globalPoint)
        engine.setPaused(true)
    }

    private func updateSelectionDrag(globalPoint: CGPoint) {
        guard let dragAction, !closed, !busy, frozenImage == nil else { return }
        let current = request.localPoint(fromScreen: globalPoint)
        let screenBounds = CGRect(origin: .zero, size: request.screenFrame.size)
        let updated = ScrollCaptureRequest.adjustedSelection(
            from: dragStartSelection, action: dragAction, start: dragStartPoint, current: current,
            in: screenBounds, scale: request.scale)
        guard updated != request.selection else { return }
        request.selection = updated
        let onScreen = request.selectionOnScreen
        border?.update(selection: onScreen)
        if let control {
            let origin = ScrollCaptureRequest.panelOrigin(selection: onScreen, size: control.frame.size, in: screenVisibleBounds)
            control.setFrameOrigin(origin)
        }
    }

    private func endSelectionDrag() {
        guard dragAction != nil else { return }
        dragAction = nil
        guard !closed, !busy, frozenImage == nil else { return }
        if request.selection == dragStartSelection {
            engine.setPaused(false)
            return
        }
        // 选区已变化：清空已拼内容，更新抓取配置后从新选区重新录制。
        model.height = 0
        model.thumbnail = nil
        model.grew = false
        engine.reset(paused: true)
        configRevision += 1
        let revision = configRevision
        let config = makeStreamConfiguration()
        Task {
            if let stream = self.stream {
                try? await stream.updateConfiguration(config)
                guard !self.closed, self.configRevision == revision, self.dragAction == nil else { return }
                self.engine.setPaused(false)
            } else {
                self.engine.setPaused(false)
                await self.startStream()
            }
        }
    }

    /// 系统中途停掉了抓取（显示器断开等）：保留已拼的内容，当作冻结。
    private func streamStopped() {
        stream = nil
    }

    func close() {
        guard !closed else { return }
        closed = true
        dragAction = nil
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
        border?.close()
        border = nil
        let handler = onClose
        onClose = nil
        handler?()
    }

    private func apply(height: Int, thumbnail: CGImage?) {
        guard !closed, frozenImage == nil, dragAction == nil else { return }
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

/// 四条独立细边面板拼成的空心可拖拽边框：选区内部完全无窗口遮挡，鼠标和滚动直接穿透给下面的 App。
@MainActor
private final class ScrollBorderFrame {
    private let panels: [ScrollBorderEdge: ScrollEdgePanel]

    init(
        selection: CGRect,
        onDragBegan: @escaping (ScrollBorderAction, CGPoint) -> Void,
        onDragChanged: @escaping (CGPoint) -> Void,
        onDragEnded: @escaping () -> Void
    ) {
        var map: [ScrollBorderEdge: ScrollEdgePanel] = [:]
        for edge in ScrollBorderEdge.allCases {
            let panel = ScrollEdgePanel(
                edge: edge,
                frame: Self.frame(for: edge, around: selection),
                onDragBegan: onDragBegan,
                onDragChanged: onDragChanged,
                onDragEnded: onDragEnded)
            map[edge] = panel
        }
        self.panels = map
    }

    func show() {
        for edge in ScrollBorderEdge.allCases {
            panels[edge]?.orderFrontRegardless()
        }
    }

    func update(selection: CGRect) {
        for edge in ScrollBorderEdge.allCases {
            guard let panel = panels[edge] else { continue }
            panel.setFrame(Self.frame(for: edge, around: selection), display: true)
            panel.contentView?.needsDisplay = true
        }
    }

    func close() {
        for edge in ScrollBorderEdge.allCases {
            panels[edge]?.orderOut(nil)
            panels[edge]?.close()
        }
    }

    private static func frame(for edge: ScrollBorderEdge, around s: CGRect) -> CGRect {
        let outer = ScrollBorderHit.outer
        let inner = ScrollBorderHit.inner
        let t = ScrollBorderHit.thickness
        switch edge {
        case .top:
            return CGRect(x: s.minX - outer, y: s.maxY - inner, width: s.width + 2 * outer, height: t)
        case .bottom:
            return CGRect(x: s.minX - outer, y: s.minY - outer, width: s.width + 2 * outer, height: t)
        case .left:
            return CGRect(x: s.minX - outer, y: s.minY + inner, width: t, height: max(s.height - 2 * inner, 1))
        case .right:
            return CGRect(x: s.maxX - inner, y: s.minY + inner, width: t, height: max(s.height - 2 * inner, 1))
        }
    }
}

/// 单条可拖拽边框面板。
private final class ScrollEdgePanel: NSPanel {
    init(
        edge: ScrollBorderEdge,
        frame: CGRect,
        onDragBegan: @escaping (ScrollBorderAction, CGPoint) -> Void,
        onDragChanged: @escaping (CGPoint) -> Void,
        onDragEnded: @escaping () -> Void
    ) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .floating
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = false
        acceptsMouseMovedEvents = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        contentView = EdgeView(
            edge: edge,
            frame: CGRect(origin: .zero, size: frame.size),
            onDragBegan: onDragBegan,
            onDragChanged: onDragChanged,
            onDragEnded: onDragEnded)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    // 选区贴近屏幕边缘时，边框外侧热区允许伸出屏幕外而不被系统弹回。
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    private final class EdgeView: NSView {
        private let edge: ScrollBorderEdge
        private let onDragBegan: (ScrollBorderAction, CGPoint) -> Void
        private let onDragChanged: (CGPoint) -> Void
        private let onDragEnded: () -> Void
        private var trackingArea: NSTrackingArea?
        private var draggingAction: ScrollBorderAction?

        init(
            edge: ScrollBorderEdge,
            frame: CGRect,
            onDragBegan: @escaping (ScrollBorderAction, CGPoint) -> Void,
            onDragChanged: @escaping (CGPoint) -> Void,
            onDragEnded: @escaping () -> Void
        ) {
            self.edge = edge
            self.onDragBegan = onDragBegan
            self.onDragChanged = onDragChanged
            self.onDragEnded = onDragEnded
            super.init(frame: frame)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let trackingArea { removeTrackingArea(trackingArea) }
            let area = NSTrackingArea(
                rect: .zero,
                options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
                owner: self,
                userInfo: nil)
            addTrackingArea(area)
            trackingArea = area
        }

        private func action(at point: CGPoint) -> ScrollBorderAction {
            switch edge {
            case .top, .bottom:
                return ScrollBorderHit.action(for: edge, along: point.x, length: bounds.width)
            case .left, .right:
                return ScrollBorderHit.action(for: edge, along: point.y, length: bounds.height)
            }
        }

        private func cursor(for action: ScrollBorderAction, dragging: Bool) -> NSCursor {
            switch action {
            case .move:
                return dragging ? .closedHand : .openHand
            case .resize(let handle):
                switch handle {
                case .left, .right: return .resizeLeftRight
                case .top, .bottom: return .resizeUpDown
                default: return .crosshair
                }
            }
        }

        override func mouseEntered(with event: NSEvent) {
            guard draggingAction == nil else { return }
            let p = convert(event.locationInWindow, from: nil)
            cursor(for: action(at: p), dragging: false).set()
        }

        override func mouseMoved(with event: NSEvent) {
            guard draggingAction == nil else { return }
            let p = convert(event.locationInWindow, from: nil)
            cursor(for: action(at: p), dragging: false).set()
        }

        override func mouseExited(with event: NSEvent) {
            guard draggingAction == nil else { return }
            NSCursor.arrow.set()
        }

        override func mouseDown(with event: NSEvent) {
            let p = convert(event.locationInWindow, from: nil)
            let act = action(at: p)
            draggingAction = act
            cursor(for: act, dragging: true).set()
            onDragBegan(act, NSEvent.mouseLocation)
        }

        override func mouseDragged(with event: NSEvent) {
            guard draggingAction != nil else { return }
            onDragChanged(NSEvent.mouseLocation)
        }

        override func mouseUp(with event: NSEvent) {
            guard draggingAction != nil else { return }
            draggingAction = nil
            onDragEnded()
            let p = convert(event.locationInWindow, from: nil)
            if bounds.contains(p) {
                cursor(for: action(at: p), dragging: false).set()
            } else {
                NSCursor.arrow.set()
            }
        }

        override func draw(_ dirtyRect: NSRect) {
            let outer = ScrollBorderHit.outer
            let inner = ScrollBorderHit.inner
            let lineWidth: CGFloat = 2
            let handleSize: CGFloat = 6
            let half = handleSize / 2
            let color = NSColor(PanelPalette.networkAccent)

            (window?.effectiveAppearance ?? effectiveAppearance).performAsCurrentDrawingAppearance {
                color.setFill()
                switch edge {
                case .top:
                    // 选区外缘 2pt 横线 + 左右 2pt 竖接缝
                    NSRect(x: outer - lineWidth, y: inner, width: bounds.width - 2 * (outer - lineWidth), height: lineWidth).fill()
                    NSRect(x: outer - lineWidth, y: 0, width: lineWidth, height: inner).fill()
                    NSRect(x: bounds.width - outer, y: 0, width: lineWidth, height: inner).fill()
                    // 左上、上中、右上控制点
                    let cy = inner + lineWidth / 2
                    for cx in [outer, bounds.width / 2, bounds.width - outer] {
                        NSRect(x: cx - half, y: cy - half, width: handleSize, height: handleSize).fill()
                    }
                case .bottom:
                    NSRect(x: outer - lineWidth, y: outer - lineWidth, width: bounds.width - 2 * (outer - lineWidth), height: lineWidth).fill()
                    NSRect(x: outer - lineWidth, y: outer, width: lineWidth, height: inner).fill()
                    NSRect(x: bounds.width - outer, y: outer, width: lineWidth, height: inner).fill()
                    // 左下、下中、右下控制点
                    let cy = outer - lineWidth / 2
                    for cx in [outer, bounds.width / 2, bounds.width - outer] {
                        NSRect(x: cx - half, y: cy - half, width: handleSize, height: handleSize).fill()
                    }
                case .left:
                    NSRect(x: outer - lineWidth, y: 0, width: lineWidth, height: bounds.height).fill()
                    let cx = outer - lineWidth / 2
                    NSRect(x: cx - half, y: bounds.height / 2 - half, width: handleSize, height: handleSize).fill()
                case .right:
                    NSRect(x: inner, y: 0, width: lineWidth, height: bounds.height).fill()
                    let cx = inner + lineWidth / 2
                    NSRect(x: cx - half, y: bounds.height / 2 - half, width: handleSize, height: handleSize).fill()
                }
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
