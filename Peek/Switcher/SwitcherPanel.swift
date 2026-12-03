import AppKit
import Observation
import SwiftUI

/// 面板的界面状态：列表和选中项、图标、抖动计数。
@MainActor
@Observable
final class SwitcherViewModel {
    var selection: SwitcherSelection
    let icons: [Int32: NSImage]
    /// 每次加一，面板据此抖一下。
    var shakeTick = 0
    /// 一行最多放几个。
    let columns: Int
    var onClick: ((Int) -> Void)?
    /// 窗口信息和展开状态。
    var windows = SwitcherWindowState<WindowRef>()
    /// 点圆点：应用序号、窗口序号。
    var onClickDots: ((Int, Int) -> Void)?
    /// 点展开列表里的一行。
    var onClickWindow: ((Int) -> Void)?

    init(selection: SwitcherSelection, icons: [Int32: NSImage], columns: Int) {
        self.selection = selection
        self.icons = icons
        self.columns = max(1, columns)
    }

    var rows: [[(offset: Int, entry: SwitcherEntry)]] {
        let all = Array(selection.entries.enumerated()).map { (offset: $0.offset, entry: $0.element) }
        return stride(from: 0, to: all.count, by: columns).map { Array(all[$0..<min($0 + columns, all.count)]) }
    }
}

/// 无边框、不抢焦点的切换面板，出现在鼠标所在屏幕正中。
@MainActor
final class SwitcherPanel {
    static let cellWidth: CGFloat = 88
    private var panel: NSPanel?
    private(set) var model: SwitcherViewModel?

    var isVisible: Bool { panel != nil }

    /// 一行能放的个数：屏幕宽度的 80% 内。
    static func columns(forScreenWidth width: CGFloat) -> Int {
        let usable = width * 0.8 - 32
        return max(3, Int(usable / cellWidth))
    }

    func show(model: SwitcherViewModel, on screen: NSScreen) {
        close()
        self.model = model
        let host = FirstMouseHostingView(rootView: SwitcherView(model: model))
        let size = host.fittingSize
        let area = screen.frame
        let frame = CGRect(
            x: area.midX - size.width / 2, y: area.midY - size.height / 2,
            width: size.width, height: size.height)

        let panel = NSPanel(
            contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.contentView = host
        panel.setFrame(frame, display: false)
        panel.orderFrontRegardless()
        self.panel = panel
    }

    /// 展开或收起后按内容重新定尺寸：上沿和水平中心不动，向下长。
    func refit() {
        DispatchQueue.main.async { [weak self] in
            guard let panel = self?.panel, let host = panel.contentView else { return }
            host.layoutSubtreeIfNeeded()
            let size = host.fittingSize
            let old = panel.frame
            let frame = CGRect(
                x: old.midX - size.width / 2, y: old.maxY - size.height, width: size.width, height: size.height)
            panel.setFrame(frame, display: true)
        }
    }

    func close() {
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
        model = nil
    }
}

private final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

// MARK: - 界面

private struct SwitcherView: View {
    let model: SwitcherViewModel
    @State private var shake: CGFloat = 0

    private var accent: Color { PanelPalette.networkAccent }

    var body: some View {
        VStack(spacing: 6) {
            ForEach(Array(model.rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: 0) {
                    ForEach(row, id: \.entry.id) { item in
                        cell(item.entry, index: item.offset, selected: item.offset == model.selection.index)
                            .onTapGesture { model.onClick?(item.offset) }
                    }
                }
            }
            windowList
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous).fill(PanelPalette.overlayBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(PanelPalette.divider, lineWidth: 1)
        )
        .padding(10)
        .modifier(SwitcherShake(amount: shake))
        .onChange(of: model.shakeTick) {
            shake = 0
            withAnimation(.linear(duration: 0.3)) { shake = 3 }
        }
    }

    /// 图标右下角的跳转字母，提示按哪个键能选中它。
    @ViewBuilder
    private func letterBadge(_ letter: Character?, selected: Bool) -> some View {
        if let letter {
            Text(String(letter))
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundStyle(selected ? Color.white : PanelPalette.textSecondary)
                .frame(minWidth: 18, minHeight: 18)
                .background(Circle().fill(selected ? accent : PanelPalette.overlayBackground))
                .overlay(Circle().strokeBorder(selected ? Color.clear : PanelPalette.divider, lineWidth: 1))
                .offset(x: 4, y: 4)
        }
    }

    /// 图标周围的窗口圆点：一个点一个窗口，空心表示最小化，超过 8 个位置时最后一个位置显示 “+n”。
    @ViewBuilder
    private func dotArc(for entry: SwitcherEntry, index: Int) -> some View {
        if let summary = model.windows.dots(for: entry.id) {
            let angles = DotArc.angles(slots: summary.slotCount)
            ZStack {
                ForEach(Array(summary.dots.enumerated()), id: \.offset) { slot, dot in
                    let radians = angles[slot] * .pi / 180
                    WindowDotView(colorIndex: dot.colorIndex, hollow: dot.isMinimized, size: 6)
                        .frame(width: 14, height: 14)
                        .contentShape(Circle())
                        .onTapGesture { model.onClickDots?(index, slot) }
                        .offset(x: cos(radians) * Self.dotRadius, y: sin(radians) * Self.dotRadius)
                }
                if summary.overflow > 0 {
                    let radians = angles[summary.slotCount - 1] * .pi / 180
                    Text("+\(summary.overflow)")
                        .font(.system(size: 9, weight: .bold, design: .rounded))
                        .foregroundStyle(PanelPalette.textSecondary)
                        .fixedSize()
                        .offset(x: cos(radians) * Self.dotRadius, y: sin(radians) * Self.dotRadius)
                }
            }
        }
    }

    private static let dotRadius: CGFloat = 36

    /// 展开的窗口列表：每行彩色圆点、标题，最小化的行尾标注。
    @ViewBuilder
    private var windowList: some View {
        if let expansion = model.windows.expansion {
            let rowHeight: CGFloat = 26
            let visible = CGFloat(min(expansion.items.count, 8))
            VStack(spacing: 0) {
                Rectangle().fill(PanelPalette.divider).frame(height: 1).padding(.vertical, 6)
                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: 0) {
                            ForEach(Array(expansion.items.enumerated()), id: \.offset) { offset, item in
                                windowRow(item, selected: offset == expansion.index, height: rowHeight)
                                    .id(offset)
                                    .onTapGesture { model.onClickWindow?(offset) }
                            }
                        }
                    }
                    .frame(height: visible * rowHeight)
                    .onChange(of: expansion.index) { proxy.scrollTo(expansion.index) }
                }
            }
            .frame(width: 300)
        }
    }

    private func windowRow(_ item: SwitcherWindowItem, selected: Bool, height: CGFloat) -> some View {
        HStack(spacing: 8) {
            WindowDotView(colorIndex: item.colorIndex, hollow: item.isMinimized, size: 8)
            Text(item.title)
                .font(.system(size: 12, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? accent : PanelPalette.textPrimary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 4)
            if item.isMinimized {
                Text(L10n.text("Minimized"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(PanelPalette.textMuted)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: height)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(selected ? accent.opacity(0.16) : Color.clear)
        )
        .contentShape(Rectangle())
    }

    private func cell(_ entry: SwitcherEntry, index: Int, selected: Bool) -> some View {
        VStack(spacing: 5) {
            Group {
                if let icon = model.icons[entry.id] {
                    Image(nsImage: icon).resizable().interpolation(.high)
                } else {
                    Image(systemName: "app").resizable().foregroundStyle(PanelPalette.textMuted)
                }
            }
            .frame(width: 52, height: 52)
            .overlay(alignment: .bottomTrailing) { letterBadge(entry.letter, selected: selected) }
            .overlay { dotArc(for: entry, index: index) }
            .padding(.top, 4)

            Text(entry.name)
                .font(.system(size: 11, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? accent : PanelPalette.textSecondary)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .frame(width: SwitcherPanel.cellWidth - 12, height: 28, alignment: .top)
        }
        .padding(.vertical, 8)
        .frame(width: SwitcherPanel.cellWidth)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(selected ? accent.opacity(0.16) : Color.clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(selected ? accent.opacity(0.7) : Color.clear, lineWidth: 1.5)
        )
        .contentShape(Rectangle())
    }
}

/// 左右抖动：`amount` 从 0 动画到 3，相当于来回 3 次。
private struct SwitcherShake: GeometryEffect {
    var amount: CGFloat

    var animatableData: CGFloat {
        get { amount }
        set { amount = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        let phase = sin(amount * .pi * 2)
        let fade = max(0, 1 - amount / 3)
        return ProjectionTransform(CGAffineTransform(translationX: 8 * phase * fade, y: 0))
    }
}


/// 窗口颜色：8 种，深浅色外观各一套。
enum WindowColors {
    static let palette: [Color] = [
        PanelPalette.dynamicHex(dark: 0x60A5FA, light: 0x2563EB),
        PanelPalette.dynamicHex(dark: 0xFB923C, light: 0xEA580C),
        PanelPalette.dynamicHex(dark: 0x4ADE80, light: 0x16A34A),
        PanelPalette.dynamicHex(dark: 0xF472B6, light: 0xDB2777),
        PanelPalette.dynamicHex(dark: 0xA78BFA, light: 0x7C3AED),
        PanelPalette.dynamicHex(dark: 0xFACC15, light: 0xCA8A04),
        PanelPalette.dynamicHex(dark: 0x22D3EE, light: 0x0891B2),
        PanelPalette.dynamicHex(dark: 0xF87171, light: 0xDC2626),
    ]

    static func color(_ index: Int) -> Color {
        palette[((index % palette.count) + palette.count) % palette.count]
    }
}

/// 一个窗口圆点：实心，最小化的画空心（描边）。
private struct WindowDotView: View {
    let colorIndex: Int
    let hollow: Bool
    let size: CGFloat

    var body: some View {
        let color = WindowColors.color(colorIndex)
        if hollow {
            Circle().strokeBorder(color, lineWidth: 1.5).frame(width: size, height: size)
        } else {
            Circle().fill(color).frame(width: size, height: size)
        }
    }
}
