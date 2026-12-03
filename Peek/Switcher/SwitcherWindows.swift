import Carbon.HIToolbox
import Foundation

// 应用切换的窗口纯逻辑：窗口过滤、数字角标、展开态的选中与导航、数字键选窗口。
// 不碰辅助功能接口和界面，窗口用泛型 `Key` 标识（实际是 AX 元素，测试里用整数）。行为见 docs/app-switcher-windows.md。

// MARK: - 过滤

enum WindowFilter {
    static let standardSubrole = "AXStandardWindow"

    /// 只保留标准窗口，面板、对话框、浮动工具窗口都不要。
    static func isListed(subrole: String?) -> Bool {
        subrole == standardSubrole
    }
}

// MARK: - 窗口项

/// 从辅助功能查到的一个窗口（或一个原生标签）。
struct WindowDescriptor<Key: Equatable> {
    var key: Key
    var title: String
    var isMinimized: Bool
    var isFullScreen: Bool
}

/// 面板里用的窗口项：显示标题和固定的颜色编号。
struct WindowItem<Key: Equatable> {
    var key: Key
    var title: String
    var isMinimized: Bool
    var isFullScreen: Bool
}

extension WindowItem: Equatable where Key: Equatable {}
extension WindowItem: Sendable where Key: Sendable {}
extension WindowDescriptor: Sendable where Key: Sendable {}

enum WindowListBuilder {
    /// 描述符 -> 窗口项：标题为空用 `fallbackTitle`（参数是从 1 开始的序号）。
    static func build<Key: Equatable>(
        _ descriptors: [WindowDescriptor<Key>],
        fallbackTitle: (Int) -> String
    ) -> [WindowItem<Key>] {
        var items: [WindowItem<Key>] = []
        for (offset, descriptor) in descriptors.enumerated() {
            let trimmed = descriptor.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let title = trimmed.isEmpty ? fallbackTitle(offset + 1) : trimmed
            items.append(WindowItem(
                key: descriptor.key, title: title, isMinimized: descriptor.isMinimized,
                isFullScreen: descriptor.isFullScreen))
        }
        return items
    }
}

// MARK: - 数字角标

enum WindowBadge {
    /// 图标左下角的窗口数角标文字：少于 2 个窗口不显示，超过 99 显示 “99+”。
    static func text(count: Int) -> String? {
        guard count >= 2 else { return nil }
        return count > 99 ? "99+" : String(count)
    }

    /// 数字键对应的窗口序号（从 0 开始）：主键盘数字行和小键盘的 1–9；0 和其他键没有。
    static func number(forKeyCode code: Int) -> Int? {
        numberByKeyCode[code]
    }

    private static let numberByKeyCode: [Int: Int] = [
        kVK_ANSI_1: 1, kVK_ANSI_2: 2, kVK_ANSI_3: 3, kVK_ANSI_4: 4, kVK_ANSI_5: 5,
        kVK_ANSI_6: 6, kVK_ANSI_7: 7, kVK_ANSI_8: 8, kVK_ANSI_9: 9,
        kVK_ANSI_Keypad1: 1, kVK_ANSI_Keypad2: 2, kVK_ANSI_Keypad3: 3, kVK_ANSI_Keypad4: 4,
        kVK_ANSI_Keypad5: 5, kVK_ANSI_Keypad6: 6, kVK_ANSI_Keypad7: 7, kVK_ANSI_Keypad8: 8,
        kVK_ANSI_Keypad9: 9,
    ]
}

// MARK: - 展开态

/// 自动展开延迟。
enum ExpandDelay {
    static let range = 200...1000
    static let step = 100
    static let defaultMilliseconds = 400

    static func clamped(_ value: Int) -> Int {
        min(max(value, range.lowerBound), range.upperBound)
    }
}

/// 一个应用的窗口列表展开后的选中与导航。
struct WindowExpansion<Key: Equatable> {
    private(set) var items: [WindowItem<Key>]
    private(set) var index: Int

    init(items: [WindowItem<Key>], index: Int = 0) {
        self.items = items
        self.index = items.indices.contains(index) ? index : 0
    }

    var current: WindowItem<Key>? { items.indices.contains(index) ? items[index] : nil }

    mutating func next() {
        guard !items.isEmpty else { return }
        index = (index + 1) % items.count
    }

    mutating func previous() {
        guard !items.isEmpty else { return }
        index = (index - 1 + items.count) % items.count
    }

    /// ↑：不在第一行就上移，返回 false；已经在第一行返回 true，表示该收起。
    mutating func up() -> Bool {
        if index <= 0 { return true }
        index -= 1
        return false
    }

    mutating func select(_ newIndex: Int) {
        guard items.indices.contains(newIndex) else { return }
        index = newIndex
    }

    /// 后台刷新到新窗口列表：按窗口识别保持选中；选中的窗口没了落在原位置附近。
    mutating func refresh(_ newItems: [WindowItem<Key>]) {
        let currentKey = current?.key
        let oldIndex = index
        items = newItems
        if let currentKey, let found = newItems.firstIndex(where: { $0.key == currentKey }) {
            index = found
        } else {
            index = newItems.isEmpty ? 0 : min(oldIndex, newItems.count - 1)
        }
    }
}

/// 面板里所有应用的窗口信息（缓存）和当前展开的那个应用。
struct SwitcherWindowState<Key: Equatable> {
    private(set) var windows: [Int32: [WindowItem<Key>]] = [:]
    private(set) var expandedPID: Int32?
    private(set) var expansion: WindowExpansion<Key>?

    init(windows: [Int32: [WindowItem<Key>]] = [:]) {
        self.windows = windows
    }

    var isExpanded: Bool { expansion != nil }

    func items(for pid: Int32) -> [WindowItem<Key>] { windows[pid] ?? [] }

    func canExpand(pid: Int32) -> Bool { items(for: pid).count >= 2 }

    /// 左下角角标文字。
    func badge(for pid: Int32) -> String? { WindowBadge.text(count: items(for: pid).count) }

    /// 展开某个应用；窗口少于 2 个返回 false。`selecting` 是初始选中的窗口序号。
    @discardableResult
    mutating func expand(pid: Int32, selecting: Int = 0) -> Bool {
        guard canExpand(pid: pid) else { return false }
        expandedPID = pid
        expansion = WindowExpansion(items: items(for: pid), index: selecting)
        return true
    }

    mutating func collapse() {
        expandedPID = nil
        expansion = nil
    }

    /// 某个应用的窗口查到了（或刷新了）。正在展开的就是它时同步列表，不足 2 个收起。
    mutating func update(pid: Int32, items newItems: [WindowItem<Key>]) {
        windows[pid] = newItems
        guard expandedPID == pid else { return }
        if newItems.count >= 2 {
            expansion?.refresh(newItems)
        } else {
            collapse()
        }
    }

    /// 应用退出：清掉它的窗口；正展开的就是它时收起。
    mutating func remove(pid: Int32) {
        windows[pid] = nil
        if expandedPID == pid { collapse() }
    }

    mutating func windowNext() { expansion?.next() }
    mutating func windowPrevious() { expansion?.previous() }

    /// ↑：在第一行时收起。
    mutating func windowUp() {
        guard var current = expansion else { return }
        if current.up() {
            collapse()
        } else {
            expansion = current
        }
    }

    /// 数字键 n（从 1 开始）：选中该应用的第 n 个窗口并展开（已展开则直接跳到该行）。
    /// 窗口少于 2 个（含数据没回来）或 n 越界返回 false，状态不变。
    @discardableResult
    mutating func selectNumber(_ number: Int, pid: Int32) -> Bool {
        let list = items(for: pid)
        guard list.count >= 2, number >= 1, number <= list.count else { return false }
        if expandedPID == pid, expansion != nil {
            expansion?.select(number - 1)
            return true
        }
        return expand(pid: pid, selecting: number - 1)
    }

    mutating func selectWindow(_ index: Int) { expansion?.select(index) }

    var selectedWindow: WindowItem<Key>? { expansion?.current }
}
