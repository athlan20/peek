import AppKit
import CoreGraphics
@preconcurrency import ScreenCaptureKit

/// 一次截图会话：持有每块屏幕的遮罩、选区、标注，处理鼠标键盘，输出结果。行为见 `docs/screenshot.md`。
@MainActor
final class ScreenshotSession {
    struct ScreenEntry {
        let snapshot: ScreenSnapshot
        let panel: OverlayPanel?
        let view: OverlayView?
    }

    enum Interaction {
        case none
        /// 按下还没动：松开算单击。
        case pending(start: CGPoint, screen: Int)
        case newSelection(start: CGPoint)
        case moveSelection(last: CGPoint)
        case resize(ScreenshotGeometry.Handle, original: CGRect)
        case drawing(start: CGPoint)
        case moveAnnotation(original: any Annotation, start: CGPoint)
    }

    enum Output { case copy, save }

    let editor = ScreenshotEditorState()
    private(set) var screens: [ScreenEntry] = []
    private let context: CaptureContext
    private let windows: [ScreenshotWindowInfo]
    private let store: SettingsStore
    private var onClose: (() -> Void)?
    /// 贴图：交出渲染好的图、倍率和选区在屏幕上的位置。
    private let onPin: (CGImage, CGFloat, CGRect) -> Void
    /// 文字识别成功后交出纯文本和选区在屏幕上的位置。
    private let onOCR: (String, CGRect?) -> Void
    /// 进入滚动截图：交出所在屏幕和选区，之后截图会话结束。
    private let onScrollCapture: (ScrollCaptureRequest) -> Void
    private var resignObserver: NSObjectProtocol?

    // 选区
    private(set) var selection: CGRect?
    private(set) var selectionScreen: Int?
    private var windowBase: AnnotationBase?
    private(set) var windowCapturePending = false
    /// 递增令牌：撤回选区或关闭会话时递增，丢弃过期的异步窗口抓取回调。
    private var windowCaptureToken: UInt64 = 0
    private var baseCache: (rect: CGRect, screen: Int, base: AnnotationBase)?
    private var ocrTask: Task<Void, Never>?
    private var ocrPending = false

    // 悬停
    private(set) var hoverScreen: Int?
    private(set) var hoverRect: CGRect?

    // 标注
    private(set) var document = AnnotationDocument()
    private(set) var preview: (any Annotation)?
    private var previewReplaces: UUID?
    private(set) var selectedID: UUID?
    private var penPoints: [CGPoint] = []
    private(set) var interaction: Interaction = .none

    init(context: CaptureContext, windows: [ScreenshotWindowInfo], store: SettingsStore,
         onPin: @escaping (CGImage, CGFloat, CGRect) -> Void,
         onOCR: @escaping (String, CGRect?) -> Void,
         onScrollCapture: @escaping (ScrollCaptureRequest) -> Void, onClose: @escaping () -> Void) {
        self.context = context
        self.onPin = onPin
        self.onOCR = onOCR
        self.onScrollCapture = onScrollCapture
        self.windows = windows
        self.store = store
        self.onClose = onClose
        self.editor.style.mosaicMode = store.screenshotMosaicMode
    }

    // MARK: - 生命周期

    func start() {
        let nsScreens = NSScreen.screens
        for snapshot in context.snapshots {
            guard let screen = nsScreens.first(where: {
                ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == snapshot.displayID
            }) else { continue }
            let index = screens.count
            let view = OverlayView(session: self, index: index, snapshot: snapshot, toolbarActions: toolbarActions)
            let panel = OverlayPanel(screen: screen, contentView: view)
            screens.append(ScreenEntry(snapshot: snapshot, panel: panel, view: view))
        }
        guard !screens.isEmpty else { close(); return }
        NSApp.activate(ignoringOtherApps: true)
        let mouse = NSEvent.mouseLocation
        let keyIndex = screens.firstIndex { $0.panel.map { NSMouseInRect(mouse, $0.frame, false) } ?? false } ?? 0
        for (i, entry) in screens.enumerated() where i != keyIndex { entry.panel?.orderFrontRegardless() }
        screens[keyIndex].panel?.makeKeyAndOrderFront(nil)
        if let view = screens[keyIndex].view, let panel = screens[keyIndex].panel {
            panel.makeFirstResponder(view)
            updateHover(screen: keyIndex, point: view.convert(panel.mouseLocationOutsideOfEventStream, from: nil))
        }
        // 用户切走（⌘Tab 等）就退出，免得遮罩留在后面。
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self, self.onClose != nil else { return }
            self.resignObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didResignActiveNotification, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.close() }
            }
        }
    }

    func close() {
        guard let handler = onClose else { return }
        onClose = nil
        ocrTask?.cancel()
        ocrTask = nil
        ocrPending = false
        editor.isMosaicMenuOpen = false
        editor.tooltip = nil
        windowCaptureToken &+= 1
        windowCapturePending = false
        interaction = .none
        preview = nil
        previewReplaces = nil
        penPoints = []
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
        resignObserver = nil
        for entry in screens {
            entry.view?.endTextEditing(commit: false)
            entry.panel?.orderOut(nil)
            entry.panel?.close()
        }
        screens = []
        NSCursor.arrow.set()
        handler()
    }

    /// 供单元测试在不创建实际窗口的情况下注入屏幕快照。
    func loadScreensForTesting(_ snapshots: [ScreenSnapshot]) {
        screens = snapshots.map { ScreenEntry(snapshot: $0, panel: nil, view: nil) }
    }

    // MARK: - 派生状态

    /// 窗口截图和已有标注都会锁定选区。
    var isLocked: Bool { windowBase != nil || windowCapturePending || !document.items.isEmpty }

    /// 要高亮（不压暗）的矩形：已有选区，否则悬停对象。
    func highlight(forScreen index: Int) -> CGRect? {
        if let selection { return selectionScreen == index ? selection : nil }
        return hoverScreen == index ? hoverRect : nil
    }

    var isEditing: Bool {
        guard selection != nil, !windowCapturePending else { return false }
        switch interaction {
        case .newSelection, .pending: return false
        default: return true
        }
    }

    /// 屏幕上要画的标注：文档里的，被移动的那个换成预览，正在画的追加在最后。
    var displayItems: [any Annotation] {
        var items = document.items
        if let preview {
            if let id = previewReplaces, let i = items.firstIndex(where: { $0.id == id }) {
                items[i] = preview
            } else {
                items.append(preview)
            }
        }
        return items
    }

    /// 当前选区对应的底图。区域截图是快照里的裁剪；窗口截图是窗口图。
    func currentBase() -> AnnotationBase? {
        guard let selection, let index = selectionScreen else { return nil }
        if let windowBase { return windowBase }
        if let cache = baseCache, cache.rect == selection, cache.screen == index { return cache.base }
        let snapshot = screens[index].snapshot
        let px = ScreenshotGeometry.pixelRect(
            for: selection, scale: snapshot.scale,
            pixelSize: CGSize(width: snapshot.image.width, height: snapshot.image.height))
        guard px.width >= 1, px.height >= 1, let cropped = snapshot.image.cropping(to: px) else { return nil }
        let base = AnnotationBase(image: cropped, scale: snapshot.scale)
        baseCache = (selection, index, base)
        return base
    }

    /// 窗口截图时用来画窗口图。
    var windowImage: CGImage? { windowBase?.image }

    func screenBounds(_ index: Int) -> CGRect {
        CGRect(origin: .zero, size: screens[index].snapshot.bounds.size)
    }

    // MARK: - 鼠标

    func mouseMoved(screen: Int, point: CGPoint) {
        guard selection == nil, case .none = interaction else { return }
        updateHover(screen: screen, point: point)
    }

    private func updateHover(screen: Int, point: CGPoint) {
        guard screens.indices.contains(screen), selection == nil else { return }
        let origin = screens[screen].snapshot.bounds.origin
        let global = ScreenshotGeometry.globalPoint(local: point, screenOrigin: origin)
        hoverScreen = screen
        if let info = ScreenshotWindowInfo.hit(windows, at: global, excludingPID: ProcessInfo.processInfo.processIdentifier) {
            hoverRect = ScreenshotGeometry.localRect(global: info.bounds, screenOrigin: origin)
        } else {
            hoverRect = screenBounds(screen)
        }
        refresh()
    }

    func mouseDown(screen: Int, point p: CGPoint, clickCount: Int) {
        guard !windowCapturePending, !ocrPending else { return }
        commitPendingText()
        if let sel = selection, selectionScreen == screen {
            if sel.contains(p) {
                if clickCount >= 2, editor.tool == nil {
                    finish(.copy)
                    return
                }
                if let tool = editor.tool {
                    beginTool(tool, at: p, in: sel, screen: screen)
                    return
                }
                let local = CGPoint(x: p.x - sel.minX, y: p.y - sel.minY)
                if let hit = document.topmostHit(at: local) {
                    selectedID = hit.id
                    syncStyleFromSelection()
                    interaction = .moveAnnotation(original: hit, start: p)
                    refresh()
                    return
                }
                selectedID = nil
                if !isLocked {
                    if let h = ScreenshotGeometry.handle(at: p, in: sel) {
                        interaction = .resize(h, original: sel)
                    } else {
                        interaction = .moveSelection(last: p)
                    }
                }
                refresh()
                return
            }
            if !isLocked, let h = ScreenshotGeometry.handle(at: p, in: sel) {
                interaction = .resize(h, original: sel)
                return
            }
            resetSelection(refreshHover: false)
        } else if selection != nil {
            resetSelection(refreshHover: false)
        }
        interaction = .pending(start: p, screen: screen)
        refresh()
    }

    /// 右键：未选中时取消截图；已选中且落在选区外（阴影处）时撤回选中并刷新当前位置悬停高亮；选区内不做处理。
    func rightMouseDown(screen: Int, point p: CGPoint) {
        guard let sel = selection else {
            close()
            return
        }
        if selectionScreen != screen || !sel.contains(p) {
            resetSelection(refreshHover: true, screen: screen, point: p)
        }
    }

    func mouseDragged(screen: Int, point p: CGPoint) {
        switch interaction {
        case .none:
            break
        case .pending(let start, let s):
            guard hypot(p.x - start.x, p.y - start.y) > 3 else { return }
            hoverRect = nil
            selectionScreen = s
            interaction = .newSelection(start: start)
            updateNewSelection(start: start, current: p, screen: s)
        case .newSelection(let start):
            if let s = selectionScreen { updateNewSelection(start: start, current: p, screen: s) }
        case .moveSelection(let last):
            guard let sel = selection, let s = selectionScreen else { return }
            let moved = ScreenshotGeometry.move(
                sel, by: CGVector(dx: p.x - last.x, dy: p.y - last.y), within: screenBounds(s))
            selection = ScreenshotGeometry.pixelAligned(moved, scale: screens[s].snapshot.scale)
            interaction = .moveSelection(last: p)
        case .resize(let handle, let original):
            guard let s = selectionScreen else { return }
            let resized = ScreenshotGeometry.resize(original, handle: handle, to: p)
            let clamped = ScreenshotGeometry.clamp(resized, to: screenBounds(s))
            selection = ScreenshotGeometry.pixelAligned(clamped, scale: screens[s].snapshot.scale)
        case .drawing(let start):
            guard let tool = editor.tool, let sel = selection else { return }
            let cp = clampPoint(p, to: sel)
            let local = CGPoint(x: cp.x - sel.minX, y: cp.y - sel.minY)
            let startLocal = CGPoint(x: start.x - sel.minX, y: start.y - sel.minY)
            preview = makePreview(tool: tool, start: startLocal, current: local)
        case .moveAnnotation(let original, let start):
            preview = original.translated(by: CGVector(dx: p.x - start.x, dy: p.y - start.y))
            previewReplaces = original.id
        }
        refresh()
    }

    func mouseUp(screen: Int, point p: CGPoint) {
        defer { refresh() }
        switch interaction {
        case .pending(let start, let s):
            interaction = .none
            clickSelect(at: start, screen: s)
        case .newSelection:
            interaction = .none
            if let sel = selection, sel.width < 8 || sel.height < 8 {
                resetSelection(refreshHover: true, screen: screen, point: p)
            }
        case .moveSelection, .resize:
            interaction = .none
        case .drawing:
            interaction = .none
            if let preview, Self.isMeaningful(preview) {
                document.add(preview)
                selectedID = nil
            }
            preview = nil
            previewReplaces = nil
            penPoints = []
            syncEditor()
        case .moveAnnotation(let original, let start):
            interaction = .none
            if let preview, hypot(p.x - start.x, p.y - start.y) > 0.5 {
                document.replace(id: original.id, with: preview)
            }
            preview = nil
            previewReplaces = nil
            syncEditor()
        case .none:
            break
        }
    }

    private func updateNewSelection(start: CGPoint, current: CGPoint, screen: Int) {
        let bounds = screenBounds(screen)
        let rect = ScreenshotGeometry.clamp(ScreenshotGeometry.rect(from: start, to: current), to: bounds)
        selection = ScreenshotGeometry.pixelAligned(rect, scale: screens[screen].snapshot.scale)
    }

    /// 单击（没有拖动）：选中悬停的窗口；没有窗口就选整块屏幕。
    private func clickSelect(at point: CGPoint, screen: Int) {
        let origin = screens[screen].snapshot.bounds.origin
        let global = ScreenshotGeometry.globalPoint(local: point, screenOrigin: origin)
        let pid = ProcessInfo.processInfo.processIdentifier
        guard let info = ScreenshotWindowInfo.hit(windows, at: global, excludingPID: pid) else {
            selection = screenBounds(screen)
            selectionScreen = screen
            hoverRect = nil
            return
        }
        let scale = screens[screen].snapshot.scale
        let local = ScreenshotGeometry.localRect(global: info.bounds, screenOrigin: origin)
        selectionScreen = screen
        hoverRect = nil
        guard let scWindow = context.scWindows[info.windowID] else {
            selection = ScreenshotGeometry.pixelAligned(ScreenshotGeometry.clamp(local, to: screenBounds(screen)), scale: scale)
            return
        }
        selection = ScreenshotGeometry.pixelAligned(local, scale: scale)
        windowCapturePending = true
        windowCaptureToken &+= 1
        let token = windowCaptureToken
        Task { [weak self] in
            var image: CGImage?
            do { image = try await ScreenCaptureService.captureWindow(scWindow, scale: scale) } catch { image = nil }
            guard let self, self.onClose != nil, self.windowCaptureToken == token else { return }
            self.windowCapturePending = false
            if let image {
                let base = AnnotationBase(image: image, scale: scale)
                self.windowBase = base
                self.selection = CGRect(origin: local.origin, size: base.logicalSize)
            } else {
                // 抓窗口失败：退回为对快照裁剪窗口范围。
                self.selection = ScreenshotGeometry.pixelAligned(
                    ScreenshotGeometry.clamp(local, to: self.screenBounds(screen)), scale: scale)
            }
            self.refresh()
        }
    }

    private func resetSelection(refreshHover: Bool, screen: Int? = nil, point: CGPoint? = nil) {
        windowCaptureToken &+= 1
        selection = nil
        selectionScreen = nil
        windowBase = nil
        windowCapturePending = false
        baseCache = nil
        document = AnnotationDocument()
        preview = nil
        previewReplaces = nil
        selectedID = nil
        penPoints = []
        interaction = .none
        editor.isMosaicMenuOpen = false
        editor.tooltip = nil
        syncEditor()
        for entry in screens { entry.view?.endTextEditing(commit: false) }
        if refreshHover, let screen, let point {
            updateHover(screen: screen, point: point)
        } else {
            hoverScreen = nil
            hoverRect = nil
        }
    }

    // MARK: - 标注绘制

    private func clampPoint(_ p: CGPoint, to r: CGRect) -> CGPoint {
        CGPoint(x: min(max(p.x, r.minX), r.maxX), y: min(max(p.y, r.minY), r.maxY))
    }

    private func beginTool(_ tool: AnnotationTool, at p: CGPoint, in sel: CGRect, screen: Int) {
        let local = CGPoint(x: p.x - sel.minX, y: p.y - sel.minY)
        switch tool {
        case .number:
            let item = NumberAnnotation(style: editor.style, center: local, number: document.nextNumber)
            document.add(item)
            selectedID = nil
            syncEditor()
            refresh()
        case .text:
            screens[screen].view?.beginTextEditing(at: p, style: editor.style)
        case .pen:
            penPoints = [local]
            preview = PenAnnotation(style: editor.style, points: penPoints)
            interaction = .drawing(start: p)
            refresh()
        default:
            interaction = .drawing(start: p)
        }
    }

    private func makePreview(tool: AnnotationTool, start: CGPoint, current: CGPoint) -> (any Annotation)? {
        let style = editor.style
        switch tool {
        case .rectangle: return RectAnnotation(style: style, rect: ScreenshotGeometry.rect(from: start, to: current))
        case .mosaic: return MosaicAnnotation(style: style, rect: ScreenshotGeometry.rect(from: start, to: current))
        case .arrow: return ArrowAnnotation(style: style, start: start, end: current)
        case .pen:
            penPoints.append(current)
            return PenAnnotation(style: style, points: penPoints)
        default: return nil
        }
    }

    private static func isMeaningful(_ a: any Annotation) -> Bool {
        switch a {
        case let r as RectAnnotation: r.rect.width >= 2 || r.rect.height >= 2
        case let m as MosaicAnnotation: m.rect.width >= 4 && m.rect.height >= 4
        case let arrow as ArrowAnnotation: hypot(arrow.end.x - arrow.start.x, arrow.end.y - arrow.start.y) >= 4
        default: true
        }
    }

    /// 文字输入框确认。`viewPoint` 是输入框左上角在遮罩视图里的位置。
    func finishText(_ text: String, at viewPoint: CGPoint, style: AnnotationStyle) {
        guard let sel = selection, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let origin = CGPoint(x: viewPoint.x - sel.minX, y: viewPoint.y - sel.minY)
        document.add(TextAnnotation(style: style, origin: origin, text: text))
        selectedID = nil
        syncEditor()
        refresh()
    }

    func commitPendingText() {
        for entry in screens { entry.view?.endTextEditing(commit: true) }
    }

    // MARK: - 工具栏动作

    private var toolbarActions: ScreenshotToolbarActions {
        ScreenshotToolbarActions(
            selectTool: { [weak self] in self?.selectTool($0) },
            setColor: { [weak self] in self?.setColor($0) },
            setLevel: { [weak self] in self?.setLevel($0) },
            setMosaicMode: { [weak self] in self?.setMosaicMode($0) },
            toggleMosaicMenu: { [weak self] in self?.toggleMosaicMenu() },
            showTooltip: { [weak self] in self?.showTooltip($0) },
            hideTooltip: { [weak self] in self?.hideTooltip($0) },
            undo: { [weak self] in self?.undo() },
            redo: { [weak self] in self?.redo() },
            cancel: { [weak self] in self?.close() },
            save: { [weak self] in self?.finish(.save) },
            copy: { [weak self] in self?.finish(.copy) },
            pin: { [weak self] in self?.pin() },
            scrollCapture: { [weak self] in self?.scrollCapture() },
            recognizeText: { [weak self] in self?.recognizeText() })
    }

    func selectTool(_ tool: AnnotationTool?) {
        commitPendingText()
        editor.isMosaicMenuOpen = false
        editor.tooltip = nil
        editor.tool = tool
        selectedID = nil
        refresh()
    }

    func setColor(_ color: AnnotationColor) {
        editor.isMosaicMenuOpen = false
        editor.tooltip = nil
        editor.style.color = color
        selectPenIfIdle()
        applyStyleToSelected()
    }

    func setLevel(_ level: Int) {
        editor.isMosaicMenuOpen = false
        editor.tooltip = nil
        editor.style.level = level
        selectPenIfIdle()
        applyStyleToSelected()
    }

    func setMosaicMode(_ mode: MosaicMode) {
        commitPendingText()
        store.screenshotMosaicMode = mode
        editor.style.mosaicMode = mode
        editor.isMosaicMenuOpen = false
        editor.tooltip = nil
        if let id = selectedID, document.items.first(where: { $0.id == id }) is MosaicAnnotation {
            applyStyleToSelected()
        } else {
            editor.tool = .mosaic
            selectedID = nil
            refresh()
        }
    }

    func toggleMosaicMenu() {
        commitPendingText()
        editor.isMosaicMenuOpen.toggle()
        if editor.isMosaicMenuOpen { editor.tooltip = nil }
        refresh()
    }

    func closeMosaicMenu() {
        guard editor.isMosaicMenuOpen else { return }
        editor.isMosaicMenuOpen = false
        refresh()
    }

    func showTooltip(_ tip: ScreenshotToolbarTooltip) {
        guard !editor.isMosaicMenuOpen else { return }
        editor.tooltip = tip
        refresh()
    }

    func hideTooltip(_ id: String) {
        guard editor.tooltip?.id == id else { return }
        editor.tooltip = nil
        refresh()
    }

    /// 没选工具时改颜色/粗细，说明要开始画：自动选上画笔，省得再去点工具。
    /// 选中了已有标注时不切，那是在改它的样式。
    private func selectPenIfIdle() {
        guard editor.tool == nil, selectedID == nil else { return }
        commitPendingText()
        editor.tool = .pen
    }

    private func applyStyleToSelected() {
        if let id = selectedID, let item = document.items.first(where: { $0.id == id }) {
            document.replace(id: id, with: item.restyled(editor.style))
            syncEditor()
        }
        refresh()
    }

    private func syncStyleFromSelection() {
        if let id = selectedID, let item = document.items.first(where: { $0.id == id }) {
            var style = item.style
            if !(item is MosaicAnnotation) {
                style.mosaicMode = store.screenshotMosaicMode
            }
            editor.style = style
        }
    }

    func undo() {
        commitPendingText()
        editor.isMosaicMenuOpen = false
        editor.tooltip = nil
        if document.undo() { afterHistoryChange() }
    }

    func redo() {
        commitPendingText()
        editor.isMosaicMenuOpen = false
        editor.tooltip = nil
        if document.redo() { afterHistoryChange() }
    }

    private func afterHistoryChange() {
        if let id = selectedID, !document.items.contains(where: { $0.id == id }) { selectedID = nil }
        syncEditor()
        refresh()
    }

    func deleteSelected() {
        guard let id = selectedID else { return }
        document.remove(id: id)
        selectedID = nil
        syncEditor()
        refresh()
    }

    private func syncEditor() {
        editor.canUndo = document.canUndo
        editor.canRedo = document.canRedo
    }

    func refresh() {
        let canScroll = canScrollCapture
        if editor.canScrollCapture != canScroll { editor.canScrollCapture = canScroll }
        let canOCR = isEditing && !windowCapturePending && !ocrPending
        if editor.canRecognizeText != canOCR { editor.canRecognizeText = canOCR }
        for entry in screens { entry.view?.sessionDidChange() }
    }

    // MARK: - 键盘

    /// 返回 true 表示已处理。
    func handleKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""
        switch event.keyCode {
        case 53:  // Esc
            close()
            return true
        case 36, 76:  // Return、小键盘 Enter
            finish(.copy)
            return true
        case 51, 117:  // Delete、Forward Delete
            deleteSelected()
            return true
        default: break
        }
        if flags.contains(.command) {
            switch chars {
            case "z":
                if flags.contains(.shift) { redo() } else { undo() }
                return true
            case "c": finish(.copy); return true
            case "s": finish(.save); return true
            case "t": pin(); return true
            case "l": scrollCapture(); return true
            default: break
            }
        }
        return false
    }

    // MARK: - 输出

    func finish(_ output: Output) {
        commitPendingText()
        guard selection != nil, !windowCapturePending, let base = currentBase() else { return }
        guard let image = ScreenshotRenderer.render(base: base, annotations: document.items),
              let png = ScreenshotRenderer.pngData(image, scale: base.scale)
        else {
            presentError(title: "Couldn’t take the screenshot", message: "The image could not be created.")
            return
        }
        switch output {
        case .copy:
            ScreenshotRenderer.copyToPasteboard(image, png: png)
            let toastCenter = selectionCenterOnScreen()
            close()
            if let toastCenter { ScreenshotToast.show("Copied to Clipboard", at: toastCenter) }
        case .save:
            saveWithPanel(image, scale: base.scale)
        }
    }

    /// 选区的屏幕坐标。
    private func selectionRectOnScreen() -> CGRect? {
        guard let selection, let index = selectionScreen, screens.indices.contains(index),
              let panel = screens[index].panel, let view = screens[index].view
        else { return nil }
        return panel.convertToScreen(view.convert(selection, to: nil))
    }

    /// 选区中心的屏幕坐标，复制提示显示在这里。
    private func selectionCenterOnScreen() -> CGPoint? {
        selectionRectOnScreen().map { CGPoint(x: $0.midX, y: $0.midY) }
    }

    /// 贴图：和复制一样渲染，关闭遮罩，在原位置按原大小开贴图窗口。不写剪贴板。
    func pin() {
        commitPendingText()
        guard isEditing, let base = currentBase(), let frame = selectionRectOnScreen(),
              let image = ScreenshotRenderer.render(base: base, annotations: document.items)
        else { return }
        close()
        onPin(image, base.scale, frame)
    }

    /// 滚动截图能不能用：区域截图（不是窗口截图）、没有标注、选区至少 40×40 点。
    var canScrollCapture: Bool {
        guard isEditing, !isLocked, let selection, selectionScreen != nil else { return false }
        return selection.width >= ScrollCaptureRequest.minSize && selection.height >= ScrollCaptureRequest.minSize
    }

    /// 识别选区底图（不含标注）里的文字。识别期间保留遮罩并禁用按钮，Esc 取消并丢弃结果。
    func recognizeText() {
        commitPendingText()
        guard isEditing, !windowCapturePending, !ocrPending,
              let base = currentBase(), let frame = selectionRectOnScreen()
        else { return }
        ocrPending = true
        refresh()
        let image = base.image
        let center = CGPoint(x: frame.midX, y: frame.midY)
        ocrTask = Task { [weak self] in
            let text = await TextRecognizer.recognize(cgImage: image)
            guard !Task.isCancelled, let self, self.onClose != nil else { return }
            self.ocrPending = false
            self.ocrTask = nil
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                self.close()
                ScreenshotToast.show("No text found", at: center)
            } else {
                let handler = self.onOCR
                self.close()
                handler(trimmed, frame)
            }
        }
    }

    /// 进入滚动截图：关闭遮罩，由模块接手录制。
    func scrollCapture() {
        commitPendingText()
        guard canScrollCapture, let selection, let index = selectionScreen, screens.indices.contains(index),
              let panel = screens[index].panel else { return }
        let entry = screens[index]
        let request = ScrollCaptureRequest(
            displayID: entry.snapshot.displayID, screenFrame: panel.frame,
            selection: selection, scale: entry.snapshot.scale)
        close()
        onScrollCapture(request)
    }

    /// 弹出系统存储对话框（见 `ScreenshotSaver`）。取消就回到编辑界面，选区和标注都保留。
    private func saveWithPanel(_ image: CGImage, scale: CGFloat) {
        switch ScreenshotSaver.save(image, scale: scale, store: store, runModal: { panel in
            self.withOverlayLowered { panel.runModal() }
        }) {
        case .saved: close()
        case .cancelled: break
        case .failed(let title, let message): presentError(title: title, message: message)
        }
    }

    /// 遮罩层级很高，会盖住系统对话框，所以弹框期间先降低遮罩层级，结束后恢复并拿回键盘焦点。
    private func withOverlayLowered<T>(_ body: () -> T) -> T {
        for entry in screens { entry.panel?.level = .normal }
        NSApp.activate(ignoringOtherApps: true)
        let result = body()
        for entry in screens { entry.panel?.level = .screenSaver }
        screens.first { $0.panel?.isVisible == true }?.panel?.makeKeyAndOrderFront(nil)
        return result
    }

    /// 遮罩层级很高会盖住提示框，所以弹框期间先降低遮罩层级。
    private func presentError(title: String.LocalizationValue, message: String.LocalizationValue) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L10n.text(title)
        alert.informativeText = L10n.text(message)
        alert.addButton(withTitle: L10n.text("OK"))
        withOverlayLowered { _ = alert.runModal() }
    }
}

extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

/// 存储对话框和写文件，截图会话与贴图窗口共用：默认打开上次保存的文件夹，默认名 `peekshot_时间戳.jpg`。
@MainActor
enum ScreenshotSaver {
    enum Result {
        case saved, cancelled
        case failed(title: String.LocalizationValue, message: String.LocalizationValue)
    }

    static func save(
        _ image: CGImage, scale: CGFloat, store: SettingsStore,
        runModal: (NSSavePanel) -> NSApplication.ModalResponse
    ) -> Result {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.jpeg, .png]
        panel.allowsOtherFileTypes = false
        panel.isExtensionHidden = false
        panel.canCreateDirectories = true
        panel.directoryURL = store.screenshotSaveDirectory()
        panel.nameFieldStringValue = ScreenshotGeometry.fileName(for: Date())

        guard runModal(panel) == .OK, let url = panel.url else { return .cancelled }

        let format = ScreenshotGeometry.saveFormat(for: url)
        guard let data = ScreenshotRenderer.encode(image, scale: scale, format: format) else {
            return .failed(title: "Couldn’t take the screenshot", message: "The image could not be created.")
        }
        do {
            try data.write(to: url, options: .atomic)
            // 下次默认打开这个文件夹，设置里的保存位置也跟着显示它。
            store.screenshotSaveDirectoryPath = url.deletingLastPathComponent().path
            return .saved
        } catch {
            return .failed(
                title: "Couldn’t save the screenshot",
                message: "Check that Peek can write to the chosen folder.")
        }
    }
}
