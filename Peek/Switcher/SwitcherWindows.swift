import Foundation

// 应用切换的窗口纯逻辑：窗口过滤、颜色编号的稳定分配与回收、圆点汇总与弧线角度、展开态的选中与导航。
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

/// 从辅助功能查到的一个窗口（或一个原生标签），还没分配颜色。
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
    /// 0..<WindowPalette.count
    var colorIndex: Int
}

extension WindowItem: Equatable where Key: Equatable {}
extension WindowItem: Sendable where Key: Sendable {}
extension WindowDescriptor: Sendable where Key: Sendable {}

enum WindowPalette {
    /// 颜色种数。
    static let count = 8
}

// MARK: - 颜色编号

/// 一个应用内的窗口颜色编号：按第一次见到的先后分配，窗口前后顺序变化不换色，关闭后编号回收。
struct WindowColorAllocator<Key: Equatable> {
    private var assigned: [(key: Key, color: Int)] = []

    init() {}

    /// 给当前这批窗口（按显示顺序）返回颜色编号。不在这批里的窗口视为已关闭，编号回收。
    mutating func assign(_ keys: [Key]) -> [Int] {
        assigned.removeAll { entry in !keys.contains { $0 == entry.key } }
        var result: [Int] = []
        for key in keys {
            if let known = assigned.first(where: { $0.key == key }) {
                result.append(known.color)
                continue
            }
            let used = Set(assigned.map(\.color))
            var color = 0
            while color < WindowPalette.count, used.contains(color) { color += 1 }
            if color >= WindowPalette.count {
                // 超过 8 个窗口：循环复用。
                color = assigned.count % WindowPalette.count
            }
            assigned.append((key: key, color: color))
            result.append(color)
        }
        return result
    }
}

enum WindowListBuilder {
    /// 描述符 -> 窗口项：分配颜色；标题为空用 `fallbackTitle`（参数是从 1 开始的序号）。
    static func build<Key: Equatable>(
        _ descriptors: [WindowDescriptor<Key>],
        allocator: inout WindowColorAllocator<Key>,
        fallbackTitle: (Int) -> String
    ) -> [WindowItem<Key>] {
        let colors = allocator.assign(descriptors.map(\.key))
        var items: [WindowItem<Key>] = []
        for (offset, descriptor) in descriptors.enumerated() {
            let trimmed = descriptor.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let title = trimmed.isEmpty ? fallbackTitle(offset + 1) : trimmed
            items.append(WindowItem(
                key: descriptor.key, title: title, isMinimized: descriptor.isMinimized,
                isFullScreen: descriptor.isFullScreen, colorIndex: colors[offset]))
        }
        return items
    }
}

// MARK: - 圆点

struct WindowDot: Equatable {
    var colorIndex: Int
    var isMinimized: Bool
}

/// 图标周围的圆点：最多 8 个位置，超出时最后一个位置显示 “+n”。
struct WindowDotSummary: Equatable {
    static let maxSlots = 8

    var dots: [WindowDot]
    /// 没画出来的窗口数；大于 0 时占第 8 个位置显示 “+n”。
    var overflow: Int

    /// 位置总数（点加上 “+n”）。
    var slotCount: Int { dots.count + (overflow > 0 ? 1 : 0) }

    /// 少于 2 个窗口返回 nil（不画）。
    static func make<Key: Equatable>(_ items: [WindowItem<Key>]) -> WindowDotSummary? {
        guard items.count >= 2 else { return nil }
        let shown = items.count <= maxSlots ? items.count : maxSlots - 1
        let dots = items.prefix(shown).map { WindowDot(colorIndex: $0.colorIndex, isMinimized: $0.isMinimized) }
        return WindowDotSummary(dots: Array(dots), overflow: items.count - shown)
    }
}

/// 圆点在图标外一圈弧上的角度。角度按屏幕坐标：0° 在正右，顺时针增大（90° 在正下）。
enum DotArc {
    /// 缺口中心：右下角。
    static let gapCenter = 45.0
    /// 缺口总宽，剩下约 300° 画点。
    static let gapWidth = 60.0
    /// 相邻两点间隔。
    static let step = 40.0

    /// `slots` 个位置的角度，以缺口对面为中心居中排列，按顺时针从弧的起点开始。
    static func angles(slots: Int) -> [Double] {
        guard slots > 0 else { return [] }
        let mid = gapCenter + 180
        let span = step * Double(slots - 1)
        let start = mid - span / 2
        return (0..<slots).map { normalized(start + step * Double($0)) }
    }

    static func normalized(_ degrees: Double) -> Double {
        var value = degrees.truncatingRemainder(dividingBy: 360)
        if value < 0 { value += 360 }
        return value
    }

    /// 某个角度是否落在右下角缺口里。
    static func isInGap(_ degrees: Double) -> Bool {
        var delta = abs(normalized(degrees) - gapCenter)
        if delta > 180 { delta = 360 - delta }
        return delta < gapWidth / 2
    }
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

    func dots(for pid: Int32) -> WindowDotSummary? { WindowDotSummary.make(items(for: pid)) }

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

    mutating func selectWindow(_ index: Int) { expansion?.select(index) }

    var selectedWindow: WindowItem<Key>? { expansion?.current }
}
