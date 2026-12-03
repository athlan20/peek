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
    /// 点左下角数字角标：应用序号。
    var onClickBadge: ((Int) -> Void)?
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
    static let cellWidth: CGFloat = 108
    private var panel: NSPanel?
    private(set) var model: SwitcherViewModel?

    var isVisible: Bool { panel != nil }

    /// 一行能放的个数：屏幕宽度的 95% 内（减去面板内外边距，左右共 48）。
    static func columns(forScreenWidth width: CGFloat) -> Int {
        let usable = width * 0.95 - 48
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
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .foregroundStyle(selected ? Color.white : PanelPalette.textSecondary)
                .frame(minWidth: 20, minHeight: 20)
                .background(Circle().fill(selected ? accent : PanelPalette.overlayBackground))
                .overlay(Circle().strokeBorder(selected ? Color.clear : PanelPalette.divider, lineWidth: 1))
                .offset(x: 4, y: 4)
        }
    }

    /// 图标左下角的窗口数角标，和右下角字母角标对称。点它展开窗口列表。
    @ViewBuilder
    private func windowCountBadge(for entry: SwitcherEntry, index: Int, selected: Bool) -> some View {
        if let text = model.windows.badge(for: entry.id) {
            Text(text)
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .foregroundStyle(selected ? Color.white : PanelPalette.textSecondary)
                .frame(minWidth: 20, minHeight: 20)
                .padding(.horizontal, text.count > 2 ? 3 : 0)
                .background(Capsule().fill(selected ? accent : PanelPalette.overlayBackground))
                .overlay(Capsule().strokeBorder(selected ? Color.clear : PanelPalette.divider, lineWidth: 1))
                .offset(x: -4, y: 4)
                .onTapGesture { model.onClickBadge?(index) }
        }
    }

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
                                windowRow(item, number: offset + 1, selected: offset == expansion.index, height: rowHeight)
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

    private func windowRow(_ item: SwitcherWindowItem, number: Int, selected: Bool, height: CGFloat) -> some View {
        HStack(spacing: 8) {
            Text(String(number))
                .font(.system(size: 11, weight: .medium, design: .rounded).monospacedDigit())
                .foregroundStyle(selected ? accent : PanelPalette.textMuted)
                .frame(width: 18, alignment: .trailing)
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
        VStack(spacing: 6) {
            Group {
                if let icon = model.icons[entry.id] {
                    Image(nsImage: icon).resizable().interpolation(.high)
                } else {
                    Image(systemName: "app").resizable().foregroundStyle(PanelPalette.textMuted)
                }
            }
            .frame(width: 68, height: 68)
            .overlay(alignment: .bottomTrailing) { letterBadge(entry.letter, selected: selected) }
            .overlay(alignment: .bottomLeading) { windowCountBadge(for: entry, index: index, selected: selected) }

            Text(entry.name)
                .font(.system(size: 12, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? accent : PanelPalette.textSecondary)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .frame(width: SwitcherPanel.cellWidth - 14, height: 32, alignment: .top)
        }
        .padding(.vertical, 10)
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
