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
                        cell(item.entry, selected: item.offset == model.selection.index)
                            .onTapGesture { model.onClick?(item.offset) }
                    }
                }
            }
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

    private func cell(_ entry: SwitcherEntry, selected: Bool) -> some View {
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
