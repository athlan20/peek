import AppKit
import SwiftUI

@main
struct PeekApp: App {
    @Environment(\.openWindow) private var openWindow
    private var languageManager: LanguageManager = .shared
    private var appearanceManager: AppearanceManager = .shared

    var body: some Scene {
        MenuBarExtra {
            PanelView()
                .environment(\.locale, languageManager.locale)
                .preferredColorScheme(appearanceManager.colorScheme)
        } label: {
            MenuBarLabel()
                .environment(\.locale, languageManager.locale)
                .task {
                    appearanceManager.applyToApplication()
                    FeatureModules.shared.applyAtLaunch()
                    StatusItemMenu.shared.install { destination in
                        NSApp.activate(ignoringOtherApps: true)
                        openWindow(value: destination)
                    }
                }
        }
        .menuBarExtraStyle(.window)

        // 独立窗口。目前内容是占位,各功能做好后替换(见 `DestinationWindow`)。
        WindowGroup("Peek", for: PanelDestination.self) { $destination in
            DestinationWindow(destination: destination ?? .home)
                .environment(\.locale, languageManager.locale)
                .preferredColorScheme(appearanceManager.colorScheme)
        } defaultValue: {
            .home
        }
        .windowResizability(.contentMinSize)
    }
}

/// 菜单栏上的 Bento 图标和用户选择的实时指标。
///
/// SwiftUI 的 `MenuBarExtra` 只会把 label 里第一个 `Image` 和第一个 `Text` 映射到 `NSStatusBarButton`，
/// 放两个 `Image` 会丢掉第二个，所以把图标与固定宽度的指标合并绘制为单张模板 `NSImage`。
private struct MenuBarLabel: View {
    var monitor: SystemMonitor = .shared
    private var menuBarMetricManager: MenuBarMetricManager = .shared

    var body: some View {
        let value = monitor.menuBarValue
        Image(nsImage: MenuBarStatusImage.render(
            value: value,
            showIcon: menuBarMetricManager.showIcon,
            networkIndicator: menuBarMetricManager.networkIndicator
        ))
        .accessibilityLabel(value.accessibilityValue.map { Text("Peek \($0)") } ?? Text("Peek"))
    }
}

/// 菜单栏状态项的单张固定宽度图像（可选左侧 15×15 Bento 图标，右侧固定宽度指标文字）：
/// - 仅图标（`.none`）：无论是否关闭图标开关，始终显示 15×15 Bento 模板图标，避免菜单栏变成空白。
/// - CPU / 内存 / 温度：按 2 位数（`99%` / `99°C`）定宽；偶发 3 位数自动微缩字号塞入同宽，零抖动。
/// - 网络：双行紧凑堆叠（上行在上、下行在下），数字按 `rateValueWidth` 固定宽度右对齐，零抖动：
///   - `arrows`：左侧绘制 `↑` / `↓` 箭头，`isTemplate = true`。
///   - `dots`：左侧绘制上行橙色 / 下行绿色圆点，`isTemplate = false`（使用动态语义色并关闭图像缓存以适配浅色/深色菜单栏）。
///   - `none`：纯数字紧凑样式，`isTemplate = true`。
@MainActor
enum MenuBarStatusImage {
    struct CacheKey: Hashable, Sendable {
        let value: MenuBarDisplayValue
        let showIcon: Bool
        let networkIndicator: MenuBarNetworkIndicator
    }

    nonisolated static let height: CGFloat = 18
    nonisolated static let iconSize: CGFloat = 15
    nonisolated static let iconGap: CGFloat = 4
    nonisolated static let arrowGap: CGFloat = 1
    nonisolated static let dotSize: CGFloat = 4
    nonisolated static let dotGap: CGFloat = 2.5
    private nonisolated static let baseFontSize: CGFloat = 12

    private nonisolated static func singleLineAttributes(fontSize: CGFloat = baseFontSize) -> [NSAttributedString.Key: Any] {
        [
            .font: NSFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .regular),
            .foregroundColor: NSColor.black,
        ]
    }

    private nonisolated static func stackedAttributes(color: NSColor = .black) -> [NSAttributedString.Key: Any] {
        [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .medium),
            .foregroundColor: color,
        ]
    }

    static let percentWidth: CGFloat = ceil(("99%" as NSString).size(withAttributes: singleLineAttributes()).width)
    static let tempWidth: CGFloat = ceil(("99°C" as NSString).size(withAttributes: singleLineAttributes()).width)
    static let arrowWidth: CGFloat = max(
        ceil(("↑" as NSString).size(withAttributes: stackedAttributes()).width),
        ceil(("↓" as NSString).size(withAttributes: stackedAttributes()).width)
    )
    static let rateValueWidth: CGFloat = ceil(("999K" as NSString).size(withAttributes: stackedAttributes()).width)

    static func networkWidth(for indicator: MenuBarNetworkIndicator) -> CGFloat {
        switch indicator {
        case .arrows:
            return arrowWidth + arrowGap + rateValueWidth
        case .dots:
            return dotSize + dotGap + rateValueWidth
        case .none:
            return rateValueWidth
        }
    }

    private static let maxCacheEntries = 128
    private static var cache: [CacheKey: NSImage] = [:]

    /// 兜底保护：`.none`（仅图标）时忽略隐藏图标配置，始终显示 Bento 图标。
    nonisolated static func effectiveShowIcon(for value: MenuBarDisplayValue, showIcon: Bool) -> Bool {
        if case .none = value {
            return true
        }
        return showIcon
    }

    static func render(
        value: MenuBarDisplayValue,
        showIcon: Bool = true,
        networkIndicator: MenuBarNetworkIndicator = .arrows
    ) -> NSImage {
        if case .none = value {
            return MenuBarBentoIcon.templateImage
        }
        let resolvedShowIcon = effectiveShowIcon(for: value, showIcon: showIcon)
        // 非网络指标统一归一化为 `.none`，避免切换网速标识时产生无意义的重复缓存项。
        let resolvedIndicator: MenuBarNetworkIndicator
        if case .network = value {
            resolvedIndicator = networkIndicator
        } else {
            resolvedIndicator = .none
        }
        let key = CacheKey(value: value, showIcon: resolvedShowIcon, networkIndicator: resolvedIndicator)
        if let cached = cache[key] {
            return cached
        }
        let image: NSImage
        switch value {
        case .none:
            return MenuBarBentoIcon.templateImage
        case .singleLine(let metric, let text):
            let width = metric == .temperature ? tempWidth : percentWidth
            image = singleLine(text, textWidth: width, showIcon: resolvedShowIcon)
        case .network(let up, let down):
            image = stackedNetwork(up: up, down: down, showIcon: resolvedShowIcon, indicator: resolvedIndicator)
        }
        if cache.count >= maxCacheEntries {
            cache.removeAll(keepingCapacity: true)
        }
        cache[key] = image
        return image
    }

    private static func singleLine(_ text: String, textWidth: CGFloat, showIcon: Bool) -> NSImage {
        let textOriginX = showIcon ? iconSize + iconGap : 0
        let totalWidth = textOriginX + textWidth
        let image = NSImage(size: NSSize(width: totalWidth, height: height), flipped: true) { _ in
            if showIcon {
                MenuBarBentoIcon.draw(in: NSRect(x: 0, y: (height - iconSize) / 2, width: iconSize, height: iconSize))
            }

            let ns = text as NSString
            var fontSize = baseFontSize
            var attrs = singleLineAttributes(fontSize: fontSize)
            var size = ns.size(withAttributes: attrs)
            // 偶发 3 位数（如 100% / 100°C）超出 2 位数框时，微缩字号适配同一固定宽度。
            if size.width > textWidth {
                fontSize = max(8.5, floor(baseFontSize * (textWidth / size.width) * 2) / 2)
                attrs = singleLineAttributes(fontSize: fontSize)
                size = ns.size(withAttributes: attrs)
                while size.width > textWidth, fontSize > 8.5 {
                    fontSize -= 0.5
                    attrs = singleLineAttributes(fontSize: fontSize)
                    size = ns.size(withAttributes: attrs)
                }
            }
            let y = (height - size.height) / 2
            ns.draw(at: NSPoint(x: textOriginX, y: y), withAttributes: attrs)
            return true
        }
        image.isTemplate = true
        return image
    }

    private static func stackedNetwork(
        up: String,
        down: String,
        showIcon: Bool,
        indicator: MenuBarNetworkIndicator
    ) -> NSImage {
        let textWidth = networkWidth(for: indicator)
        let textOriginX = showIcon ? iconSize + iconGap : 0
        let totalWidth = textOriginX + textWidth
        let rowHeight = height / 2
        let isDots = indicator == .dots
        let minDigitsOffset: CGFloat
        switch indicator {
        case .arrows:
            minDigitsOffset = arrowWidth + arrowGap
        case .dots:
            minDigitsOffset = dotSize + dotGap
        case .none:
            minDigitsOffset = 0
        }

        let image = NSImage(size: NSSize(width: totalWidth, height: height), flipped: true) { _ in
            // 彩色圆点模式不能作为模板图，使用动态语义色 labelColor 跟随当前 NSAppearance.currentDrawing()，
            // 避免浅色/深色菜单栏或不同壁纸下文字与图标对比度不足。
            let foregroundColor: NSColor = isDots ? .labelColor : .black
            if showIcon {
                MenuBarBentoIcon.draw(
                    in: NSRect(x: 0, y: (height - iconSize) / 2, width: iconSize, height: iconSize),
                    fillColor: foregroundColor
                )
            }

            let attrs = stackedAttributes(color: foregroundColor)
            let upText = up as NSString
            let downText = down as NSString

            let textHeight = upText.size(withAttributes: attrs).height
            let topY = (rowHeight - textHeight) / 2
            let bottomY = rowHeight + (rowHeight - textHeight) / 2

            switch indicator {
            case .arrows:
                ("↑" as NSString).draw(at: NSPoint(x: textOriginX, y: topY), withAttributes: attrs)
                ("↓" as NSString).draw(at: NSPoint(x: textOriginX, y: bottomY), withAttributes: attrs)
            case .dots:
                let topDotY = (rowHeight - dotSize) / 2
                let bottomDotY = rowHeight + (rowHeight - dotSize) / 2
                NSColor.systemOrange.setFill()
                NSBezierPath(ovalIn: NSRect(x: textOriginX, y: topDotY, width: dotSize, height: dotSize)).fill()
                NSColor.systemGreen.setFill()
                NSBezierPath(ovalIn: NSRect(x: textOriginX, y: bottomDotY, width: dotSize, height: dotSize)).fill()
            case .none:
                break
            }

            let upWidth = upText.size(withAttributes: attrs).width
            upText.draw(
                at: NSPoint(x: textOriginX + max(minDigitsOffset, textWidth - upWidth), y: topY),
                withAttributes: attrs)

            let downWidth = downText.size(withAttributes: attrs).width
            downText.draw(
                at: NSPoint(x: textOriginX + max(minDigitsOffset, textWidth - downWidth), y: bottomY),
                withAttributes: attrs)
            return true
        }
        if isDots {
            image.isTemplate = false
            // 禁用 NSImage 内部按尺寸缓存位图：菜单栏在浅色/深色外观或壁纸亮度切换时，
            // drawingHandler 会以新的 NSAppearance.currentDrawing() 重新绘制，避免残留旧颜色。
            image.cacheMode = .never
        } else {
            image.isTemplate = true
        }
        return image
    }
}

/// 与 `AppIcon.icns` 一致的非对称 2×2 Bento 网格菜单栏模板图标（自动适配浅色/深色系统菜单栏）。
private enum MenuBarBentoIcon {
    @MainActor
    static let templateImage: NSImage = {
        let size = NSSize(width: 15, height: 15)
        let image = NSImage(size: size, flipped: true) { _ in
            draw(in: NSRect(origin: .zero, size: size))
            return true
        }
        image.isTemplate = true
        return image
    }()

    nonisolated static func draw(in bounds: NSRect, fillColor: NSColor = .black) {
        fillColor.setFill()
        let radius: CGFloat = 1.6
        let gap: CGFloat = 1.6
        let marginX: CGFloat = 1.0
        let marginY: CGFloat = 1.0
        let originX = bounds.minX + marginX
        let originY = bounds.minY + marginY
        let totalW = bounds.width - marginX * 2
        let totalH = bounds.height - marginY * 2
        let rowH = (totalH - gap) / 2
        let wideW = (totalW - gap) * 0.62
        let narrowW = totalW - gap - wideW

        let rects = [
            // 左上（宽）
            NSRect(x: originX, y: originY, width: wideW, height: rowH),
            // 右上（窄）
            NSRect(x: originX + wideW + gap, y: originY, width: narrowW, height: rowH),
            // 左下（窄）
            NSRect(x: originX, y: originY + rowH + gap, width: narrowW, height: rowH),
            // 右下（宽）
            NSRect(x: originX + narrowW + gap, y: originY + rowH + gap, width: wideW, height: rowH),
        ]
        for rect in rects {
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
        }
    }
}
