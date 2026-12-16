import Observation
import SwiftUI

extension MosaicMode {
    var title: LocalizedStringKey {
        switch self {
        case .pixelate: "Mosaic"
        case .blur: "Gaussian Blur"
        }
    }
}

/// 标注工具。
enum AnnotationTool: String, CaseIterable, Identifiable {
    case rectangle, arrow, text, mosaic, number, pen

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .rectangle: "rectangle"
        case .arrow: "arrow.up.right"
        case .text: "textformat"
        case .mosaic: "squareshape.split.3x3"
        case .number: "1.circle"
        case .pen: "pencil.tip"
        }
    }

    var help: LocalizedStringKey {
        switch self {
        case .rectangle: "Rectangle"
        case .arrow: "Arrow"
        case .text: "Text"
        case .mosaic: "Mosaic"
        case .number: "Number"
        case .pen: "Pen"
        }
    }
}

/// 工具栏与贴图按钮共用的快速悬停提示。
struct ScreenshotToolbarTooltip {
    enum Source { case toolbar, pin }

    static let coordinateSpace = "screenshotTooltipHost"

    let id: String
    let text: LocalizedStringKey
    let anchorInHost: CGRect
    let source: Source
}

/// 工具栏观察的编辑状态。真正的数据在 `ScreenshotSession`，这里只是同步给界面看的一份。
@MainActor
@Observable
final class ScreenshotEditorState {
    var tool: AnnotationTool?
    var style = AnnotationStyle()
    var isMosaicMenuOpen = false
    var tooltip: ScreenshotToolbarTooltip?
    var canUndo = false
    var canRedo = false
    /// 滚动截图可用：区域截图、没有标注、选区够大（见 `docs/screenshot.md` 第 13 节）。
    var canScrollCapture = false
    /// 文字识别可用：选区已就绪，窗口截图抓取完成，且当前没有识别任务。
    var canRecognizeText = false
}

/// 工具栏回调。
struct ScreenshotToolbarActions {
    var selectTool: (AnnotationTool?) -> Void
    var setColor: (AnnotationColor) -> Void
    var setLevel: (Int) -> Void
    var setMosaicMode: (MosaicMode) -> Void
    var toggleMosaicMenu: () -> Void
    var showTooltip: (ScreenshotToolbarTooltip) -> Void
    var hideTooltip: (String) -> Void
    var undo: () -> Void
    var redo: () -> Void
    var cancel: () -> Void
    var save: () -> Void
    var copy: () -> Void
    var pin: () -> Void
    var scrollCapture: () -> Void
    var recognizeText: () -> Void
}

/// 选区旁的工具栏：一行，细边框胶囊，当前项用皮肤强调色。
struct ScreenshotToolbarView: View {
    // 宽度按内容算出来，加按钮时不会再溢出边框。
    private static let spacing: CGFloat = 4
    private static let padding: CGFloat = 8
    private static let iconWidth: CGFloat = 26
    private static let mosaicExtraWidth: CGFloat = 10
    private static let dotWidth: CGFloat = 19  // 13 + 2 × 3
    private static let levelWidth: CGFloat = 22
    private static let separatorWidth: CGFloat = 5  // 1 + 2 × 2
    private static let iconCount = AnnotationTool.allCases.count + 7  // 撤销、重做、滚动截图、识别文字、取消、保存、复制
    private static let separatorCount = 5
    static let size: CGSize = {
        // 分步累加：写成一个长表达式时，CI 上较老的 Xcode 类型检查会超时。
        let colorCount = AnnotationColor.allCases.count
        let levelCount = 3
        let items: Int = iconCount + colorCount + levelCount + separatorCount
        var width: CGFloat = 0
        width += CGFloat(iconCount) * iconWidth + mosaicExtraWidth
        width += CGFloat(colorCount) * dotWidth
        width += CGFloat(levelCount) * levelWidth
        width += CGFloat(separatorCount) * separatorWidth
        width += CGFloat(items - 1) * spacing
        width += 2 * padding
        return CGSize(width: width.rounded(.up), height: 36)
    }()

    /// 马赛克组合按钮在工具栏内的位置，用来给下拉菜单对齐。
    static let mosaicAnchorRect: CGRect = {
        let index = AnnotationTool.allCases.firstIndex(of: .mosaic) ?? 3
        let x = padding + CGFloat(index) * (iconWidth + spacing)
        return CGRect(x: x, y: 0, width: iconWidth + mosaicExtraWidth, height: size.height)
    }()

    @Environment(\.locale) private var locale
    var state: ScreenshotEditorState
    var actions: ScreenshotToolbarActions

    private var accent: Color { PanelPalette.networkAccent }
    private var isChineseLocale: Bool {
        if locale == .autoupdatingCurrent {
            return Locale.preferredLanguages.first?.hasPrefix("zh") == true
        }
        return locale.identifier.hasPrefix("zh")
    }

    var body: some View {
        HStack(spacing: Self.spacing) {
            ForEach(AnnotationTool.allCases) { tool in
                if tool == .mosaic {
                    mosaicToolButton
                } else {
                    iconButton(tool.symbol, id: "tool.\(tool.rawValue)", help: tool.help, active: state.tool == tool) {
                        actions.selectTool(state.tool == tool ? nil : tool)
                    }
                }
            }
            separator
            ForEach(AnnotationColor.allCases) { color in
                colorDot(color)
            }
            separator
            ForEach(0..<3, id: \.self) { level in
                levelButton(level)
            }
            separator
            iconButton(
                "arrow.uturn.backward", id: "action.undo", help: "Undo (⌘Z)",
                enabled: state.canUndo, action: actions.undo)
            iconButton(
                "arrow.uturn.forward", id: "action.redo", help: "Redo (⇧⌘Z)",
                enabled: state.canRedo, action: actions.redo)
            separator
            iconButton(
                "rectangle.expand.vertical", id: "action.scroll", help: "Scrolling Capture (⌘L)",
                enabled: state.canScrollCapture, action: actions.scrollCapture)
            customIconButton(
                id: "action.ocr", help: "Recognize Text",
                enabled: state.canRecognizeText, action: actions.recognizeText
            ) {
                OCRToolbarIcon(isChinese: isChineseLocale)
            }
            separator
            iconButton("xmark", id: "action.cancel", help: "Cancel (Esc)", action: actions.cancel)
            iconButton("square.and.arrow.down", id: "action.save", help: "Save (⌘S)", action: actions.save)
            iconButton("doc.on.doc", id: "action.copy", help: "Copy and finish (↩)", tint: accent, action: actions.copy)
        }
        .padding(.horizontal, Self.padding)
        .frame(width: Self.size.width, height: Self.size.height)
        .background {
            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(PanelPalette.overlayBackground)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(accent.opacity(0.5), lineWidth: 1)
        }
        .coordinateSpace(name: ScreenshotToolbarTooltip.coordinateSpace)
    }

    private var separator: some View {
        Rectangle().fill(PanelPalette.divider).frame(width: 1, height: 16).padding(.horizontal, 2)
    }

    private var mosaicToolButton: some View {
        let active = state.tool == .mosaic
        let highlighted = active || state.isMosaicMenuOpen
        return HStack(spacing: 0) {
            ScreenshotTooltipButton(
                id: "tool.mosaic",
                help: state.style.mosaicMode.title,
                source: .toolbar,
                suppressed: state.isMosaicMenuOpen,
                onShow: actions.showTooltip,
                onHide: actions.hideTooltip
            ) {
                actions.selectTool(active ? nil : .mosaic)
            } label: {
                Image(systemName: state.style.mosaicMode.symbol)
                    .environment(\.locale, Locale(identifier: "en"))
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(highlighted ? accent : PanelPalette.textPrimary)
                    .frame(width: 24, height: 26)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
            }

            ScreenshotTooltipButton(
                id: "tool.mosaic.menu",
                help: "Mosaic Style",
                source: .toolbar,
                suppressed: state.isMosaicMenuOpen,
                onShow: actions.showTooltip,
                onHide: actions.hideTooltip
            ) {
                actions.toggleMosaicMenu()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 7.5, weight: .semibold))
                    .foregroundStyle(highlighted ? accent : PanelPalette.textSecondary)
                    .frame(width: 12, height: 26)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
            }
        }
        .frame(width: Self.iconWidth + Self.mosaicExtraWidth, height: 26)
        .background {
            if highlighted {
                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(accent.opacity(0.16))
            }
        }
        .frame(maxHeight: .infinity)
    }

    private func iconButton(
        _ symbol: String, id: String, help: LocalizedStringKey, active: Bool = false, enabled: Bool = true,
        tint: Color? = nil, action: @escaping () -> Void
    ) -> some View {
        customIconButton(id: id, help: help, active: active, enabled: enabled, tint: tint, action: action) {
            Image(systemName: symbol)
                // 有些符号（如 textformat）在中文环境下会换成“格式”字样，图标一律用拉丁字形。
                .environment(\.locale, Locale(identifier: "en"))
                .font(.system(size: 13, weight: .regular))
        }
    }

    private func customIconButton<Icon: View>(
        id: String, help: LocalizedStringKey, active: Bool = false, enabled: Bool = true,
        tint: Color? = nil, action: @escaping () -> Void, @ViewBuilder icon: @escaping () -> Icon
    ) -> some View {
        ScreenshotTooltipButton(
            id: id,
            help: help,
            source: .toolbar,
            enabled: enabled,
            suppressed: state.isMosaicMenuOpen,
            onShow: actions.showTooltip,
            onHide: actions.hideTooltip,
            action: action
        ) {
            icon()
                .foregroundStyle(active ? accent : (tint ?? PanelPalette.textPrimary))
                .frame(width: Self.iconWidth, height: 26)
                .background {
                    if active {
                        RoundedRectangle(cornerRadius: 6, style: .continuous).fill(accent.opacity(0.16))
                    }
                }
                .opacity(enabled ? 1 : 0.35)
                // 可点范围撑满工具栏高度，点偏一点也算点中。
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
        }
    }

    private func colorDot(_ color: AnnotationColor) -> some View {
        let selected = state.style.color == color
        return ScreenshotTooltipButton(
            id: "color.\(color.rawValue)",
            help: Self.colorHelp(color),
            source: .toolbar,
            suppressed: state.isMosaicMenuOpen,
            onShow: actions.showTooltip,
            onHide: actions.hideTooltip
        ) {
            actions.setColor(color)
        } label: {
            Circle()
                .fill(Color(nsColor: color.nsColor))
                .overlay { Circle().strokeBorder(PanelPalette.textPrimary.opacity(0.25), lineWidth: 0.5) }
                .frame(width: 13, height: 13)
                .padding(3)
                .overlay {
                    if selected { Circle().strokeBorder(accent, lineWidth: 1.5) }
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
        }
    }

    private func levelButton(_ level: Int) -> some View {
        let selected = state.style.clampedLevel == level
        return ScreenshotTooltipButton(
            id: "level.\(level)",
            help: level == 0 ? "Thin" : level == 1 ? "Medium" : "Thick",
            source: .toolbar,
            suppressed: state.isMosaicMenuOpen,
            onShow: actions.showTooltip,
            onHide: actions.hideTooltip
        ) {
            actions.setLevel(level)
        } label: {
            Circle()
                .fill(selected ? accent : PanelPalette.textSecondary)
                .frame(width: CGFloat(4 + level * 3), height: CGFloat(4 + level * 3))
                .frame(width: Self.levelWidth, height: 22)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
        }
    }

    private static func colorHelp(_ color: AnnotationColor) -> LocalizedStringKey {
        switch color {
        case .red: "Red"
        case .green: "Green"
        case .white: "White"
        case .black: "Black"
        }
    }
}

/// 带快速悬停提示的按钮：延迟和视觉与主面板底部的 `PanelTooltipBubble` 一致。
struct ScreenshotTooltipButton<Label: View>: View {
    let id: String
    let help: LocalizedStringKey
    let source: ScreenshotToolbarTooltip.Source
    var enabled: Bool = true
    var suppressed: Bool = false
    let onShow: (ScreenshotToolbarTooltip) -> Void
    let onHide: (String) -> Void
    let action: () -> Void
    @ViewBuilder let label: () -> Label

    @State private var isHovered = false
    @State private var clickSuppressed = false
    @State private var frameInHost: CGRect = .zero

    private var hoverKey: String { "\(isHovered)-\(suppressed)-\(clickSuppressed)" }

    var body: some View {
        Button {
            clickSuppressed = true
            onHide(id)
            action()
        } label: {
            label()
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(Text(help))
        .background {
            GeometryReader { geo in
                let frame = geo.frame(in: .named(ScreenshotToolbarTooltip.coordinateSpace))
                Color.clear
                    .onAppear { frameInHost = frame }
                    .onChange(of: frame) { _, newValue in frameInHost = newValue }
            }
        }
        .onHover { hovering in
            isHovered = hovering
            if !hovering {
                clickSuppressed = false
                onHide(id)
            }
        }
        .task(id: hoverKey) {
            guard isHovered, !suppressed, !clickSuppressed else {
                onHide(id)
                return
            }
            try? await Task.sleep(for: PanelTooltipBubble.delay)
            if !Task.isCancelled, isHovered, !suppressed, !clickSuppressed {
                onShow(ScreenshotToolbarTooltip(id: id, text: help, anchorInHost: frameInHost, source: source))
            }
        }
        .onDisappear { onHide(id) }
    }
}

/// 马赛克模式下拉菜单：风格与工具栏一致。
struct MosaicModeMenuView: View {
    static let size = CGSize(width: 148, height: 64)

    var state: ScreenshotEditorState
    var onSelect: (MosaicMode) -> Void

    @State private var hovered: MosaicMode?
    private var accent: Color { PanelPalette.networkAccent }

    var body: some View {
        VStack(spacing: 2) {
            ForEach(MosaicMode.allCases) { mode in
                let selected = state.style.mosaicMode == mode
                let isHovered = hovered == mode
                Button {
                    onSelect(mode)
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: mode.symbol)
                            .environment(\.locale, Locale(identifier: "en"))
                            .font(.system(size: 12, weight: .regular))
                            .foregroundStyle(selected ? accent : PanelPalette.textPrimary)
                            .frame(width: 16)
                        Text(mode.title)
                            .font(.system(size: 12, weight: selected ? .medium : .regular))
                            .foregroundStyle(PanelPalette.textPrimary)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        if selected {
                            Image(systemName: "checkmark")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(accent)
                        }
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 26)
                    .frame(maxWidth: .infinity)
                    .background {
                        if isHovered {
                            RoundedRectangle(cornerRadius: 6, style: .continuous).fill(PanelPalette.pillHover)
                        } else if selected {
                            RoundedRectangle(cornerRadius: 6, style: .continuous).fill(accent.opacity(0.12))
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hovered = $0 ? mode : (hovered == mode ? nil : hovered) }
            }
        }
        .padding(5)
        .frame(width: Self.size.width, height: Self.size.height)
        .background {
            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(PanelPalette.overlayBackground)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(accent.opacity(0.5), lineWidth: 1)
        }
        .shadow(color: PanelPalette.cardShadow, radius: 6, x: 0, y: 2)
    }
}

/// 文字识别图标：四角取景框中间嵌“文”（中文界面）或“T”（英文界面）。
private struct OCRToolbarIcon: View {
    let isChinese: Bool

    var body: some View {
        ZStack {
            ViewfinderCornersShape()
                .stroke(style: StrokeStyle(lineWidth: 1.3, lineCap: .round, lineJoin: .round))
            Text(isChinese ? "文" : "T")
                .font(.system(size: isChinese ? 8.5 : 9, weight: isChinese ? .medium : .semibold, design: .rounded))
        }
        .frame(width: 14, height: 14)
    }
}

private struct ViewfinderCornersShape: Shape {
    func path(in rect: CGRect) -> Path {
        let inset: CGFloat = 0.75
        let minX = rect.minX + inset
        let maxX = rect.maxX - inset
        let minY = rect.minY + inset
        let maxY = rect.maxY - inset
        let arm: CGFloat = 3.5
        let radius: CGFloat = 1.6

        var path = Path()
        // 左上
        path.move(to: CGPoint(x: minX, y: minY + arm))
        path.addArc(
            tangent1End: CGPoint(x: minX, y: minY),
            tangent2End: CGPoint(x: minX + arm, y: minY),
            radius: radius)
        path.addLine(to: CGPoint(x: minX + arm, y: minY))
        // 右上
        path.move(to: CGPoint(x: maxX - arm, y: minY))
        path.addArc(
            tangent1End: CGPoint(x: maxX, y: minY),
            tangent2End: CGPoint(x: maxX, y: minY + arm),
            radius: radius)
        path.addLine(to: CGPoint(x: maxX, y: minY + arm))
        // 右下
        path.move(to: CGPoint(x: maxX, y: maxY - arm))
        path.addArc(
            tangent1End: CGPoint(x: maxX, y: maxY),
            tangent2End: CGPoint(x: maxX - arm, y: maxY),
            radius: radius)
        path.addLine(to: CGPoint(x: maxX - arm, y: maxY))
        // 左下
        path.move(to: CGPoint(x: minX + arm, y: maxY))
        path.addArc(
            tangent1End: CGPoint(x: minX, y: maxY),
            tangent2End: CGPoint(x: minX, y: maxY - arm),
            radius: radius)
        path.addLine(to: CGPoint(x: minX, y: maxY - arm))
        return path
    }
}
