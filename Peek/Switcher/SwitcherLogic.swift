import Carbon.HIToolbox
import Foundation

// 应用切换的纯逻辑：呼出键、拼音首字母、最近使用排序、选中项与字母轮换、按键状态机。
// 不碰 AppKit 窗口和系统事件，所以都能直接单元测试。行为见 docs/app-switcher.md。

// MARK: - 呼出键

/// 呼出快捷键：修饰键 + Tab。
enum SwitcherTrigger: String, CaseIterable, Identifiable, Sendable {
    case optionTab
    case commandTab

    var id: String { rawValue }

    var modifier: SwitcherModifiers {
        switch self {
        case .optionTab: .option
        case .commandTab: .command
        }
    }

    var displayString: String {
        switch self {
        case .optionTab: "⌥ Tab"
        case .commandTab: "⌘ Tab"
        }
    }
}

// MARK: - 拼音首字母

enum PinyinInitials {
    /// 名字的“首字母串”：每个汉字取拼音首字母，每个英文单词取首字母，数字和符号跳过。全部大写。
    static func initials(of name: String) -> String {
        var result = ""
        var previousIsLetter = false
        for ch in name {
            if let letter = asciiLetter(ch) {
                if !previousIsLetter { result.append(letter) }
                previousIsLetter = true
                continue
            }
            previousIsLetter = false
            if let letter = pinyinInitial(of: ch) { result.append(letter) }
        }
        return result
    }

    /// 用来匹配按键的字母：首字母串的第一个字符。
    static func firstLetter(of name: String) -> Character? {
        initials(of: name).first
    }

    private static func asciiLetter(_ ch: Character) -> Character? {
        guard ch.isASCII, ch.isLetter else { return nil }
        return Character(ch.uppercased())
    }

    /// 非 ASCII 字符（汉字）转拼音取首字母；转不出拉丁字母的返回 nil。
    private static func pinyinInitial(of ch: Character) -> Character? {
        let text = NSMutableString(string: String(ch))
        guard CFStringTransform(text, nil, kCFStringTransformMandarinLatin, false),
              CFStringTransform(text, nil, kCFStringTransformStripDiacritics, false)
        else { return nil }
        guard let first = (text as String).first, let letter = asciiLetter(first) else { return nil }
        return letter
    }
}

// MARK: - 最近使用顺序

/// 最近使用列表（MRU）：最近激活的在最前。`ID` 通常是进程号。
struct MRUList<ID: Hashable> {
    private(set) var order: [ID] = []

    init(_ initial: [ID] = []) {
        for id in initial where !order.contains(id) { order.append(id) }
    }

    /// 某个应用被激活：移到最前。
    mutating func activated(_ id: ID) {
        order.removeAll { $0 == id }
        order.insert(id, at: 0)
    }

    mutating func remove(_ id: ID) {
        order.removeAll { $0 == id }
    }

    mutating func removeAll() {
        order.removeAll()
    }

    /// 按 MRU 排出当前存活的应用：没有记录的（比如启用后才启动、还没激活过的）接在最后，保持传入顺序。
    func sorted(live: [ID]) -> [ID] {
        let liveSet = Set(live)
        var result = order.filter { liveSet.contains($0) }
        let known = Set(result)
        for id in live where !known.contains(id) && !result.contains(id) { result.append(id) }
        return result
    }
}

// MARK: - 选中状态

struct SwitcherEntry: Equatable, Identifiable {
    let id: Int32  // 进程号
    let name: String
    /// 用于字母跳转的大写字母，没有则为 nil。
    let letter: Character?
}

/// 面板里的列表和选中项。导航、字母跳转与轮换、删除条目后的选中落点都在这里。
struct SwitcherSelection {
    private(set) var entries: [SwitcherEntry]
    private(set) var index: Int
    private var lastLetter: Character?

    /// 初始选中：默认第二格（上一个用过的应用），`reverse` 选最后一格。
    /// 当前前台应用不在列表里（比如 Peek 自己的窗口在前台）时，第一格就是上一个应用，`skipsFirst` 传 false。
    init(entries: [SwitcherEntry], reverse: Bool = false, skipsFirst: Bool = true) {
        self.entries = entries
        if entries.count < 2 {
            index = 0
        } else if reverse {
            index = entries.count - 1
        } else {
            index = skipsFirst ? 1 : 0
        }
    }

    var isEmpty: Bool { entries.isEmpty }
    var current: SwitcherEntry? { entries.indices.contains(index) ? entries[index] : nil }

    mutating func next() {
        guard !entries.isEmpty else { return }
        index = (index + 1) % entries.count
        lastLetter = nil
    }

    mutating func previous() {
        guard !entries.isEmpty else { return }
        index = (index - 1 + entries.count) % entries.count
        lastLetter = nil
    }

    mutating func select(_ newIndex: Int) {
        guard entries.indices.contains(newIndex) else { return }
        index = newIndex
        lastLetter = nil
    }

    /// 按字母跳转。同一个字母连续按，依次轮换匹配项；没有匹配返回 false，选中不变。
    @discardableResult
    mutating func jump(to letter: Character) -> Bool {
        let key = Character(letter.uppercased())
        let matches = entries.indices.filter { entries[$0].letter == key }
        guard let first = matches.first else { return false }
        if lastLetter == key, let after = matches.first(where: { $0 > index }) {
            index = after
        } else {
            // 第一次按这个字母，或已经到最后一个匹配：回到第一个匹配。
            index = first
        }
        lastLetter = key
        return true
    }

    /// 列表里去掉一个应用（它退出了）。选中项落在原位置的下一个，没有则上一个。
    mutating func remove(id: Int32) {
        guard let removed = entries.firstIndex(where: { $0.id == id }) else { return }
        entries.remove(at: removed)
        lastLetter = nil
        if entries.isEmpty {
            index = 0
        } else if removed < index {
            index -= 1
        } else if index >= entries.count {
            index = entries.count - 1
        }
    }
}

// MARK: - 按键状态机

struct SwitcherModifiers: OptionSet, Sendable {
    let rawValue: Int
    static let shift = SwitcherModifiers(rawValue: 1)
    static let control = SwitcherModifiers(rawValue: 2)
    static let option = SwitcherModifiers(rawValue: 4)
    static let command = SwitcherModifiers(rawValue: 8)
}

enum SwitcherKeyKind: Sendable { case down, up, flagsChanged }

struct SwitcherKeyInput: Sendable {
    var kind: SwitcherKeyKind
    var keyCode: Int
    var modifiers: SwitcherModifiers
    var isRepeat = false
}

enum SwitcherCommand: Equatable, Sendable {
    case open(reverse: Bool)
    case next
    case previous
    case commit
    case cancel
    case quit
    case letter(Character)
    /// 展开当前应用的窗口列表（↓）。
    case expand
    /// 收起窗口列表（Esc 或 ↑ 已在第一行）。没有展开时模块忽略。
    case collapse
    /// 展开态下在窗口之间移动。
    case windowNext
    case windowPrevious
    /// 展开态下的 ↑：上移，已在第一个时收起。
    case windowUp
    /// 数字键 1–9：选中当前应用的第 n 个窗口。
    case number(Int)
    /// 展开态下 ⌫：关闭选中的窗口。
    case closeWindow
}

struct SwitcherKeyResult: Equatable {
    var swallow: Bool
    var command: SwitcherCommand?
}

/// 呼出键和面板期间按键的判断。输入一个按键事件，输出“是否吞掉”和“要做什么”。
struct SwitcherKeyMachine {
    var trigger: SwitcherTrigger
    private(set) var isActive = false
    /// 窗口列表是否展开，由模块在展开和收起时同步设置。展开时 Tab、方向键、Esc、⌫ 的含义不同。
    var windowsExpanded = false
    /// 已吞掉 keyDown 的按键，对应的 keyUp 也要吞掉。
    private var swallowedDown = Set<Int>()

    init(trigger: SwitcherTrigger = .commandTab) {
        self.trigger = trigger
    }

    /// 面板被外部关掉（没有可列的应用等）时，让状态机回到空闲。
    mutating func reset() {
        isActive = false
        windowsExpanded = false
        swallowedDown.removeAll()
    }

    /// 面板已经被外部关闭，但修饰键可能还按着：回到空闲，已吞的按键抬起时仍然吞掉。
    mutating func deactivate() {
        isActive = false
        windowsExpanded = false
    }

    mutating func handle(_ input: SwitcherKeyInput) -> SwitcherKeyResult {
        switch input.kind {
        case .flagsChanged:
            guard isActive, !input.modifiers.contains(trigger.modifier) else {
                return SwitcherKeyResult(swallow: false, command: nil)
            }
            isActive = false
            return SwitcherKeyResult(swallow: false, command: .commit)
        case .up:
            let swallow = swallowedDown.remove(input.keyCode) != nil
            return SwitcherKeyResult(swallow: swallow, command: nil)
        case .down:
            return isActive ? handleActiveKeyDown(input) : handleIdleKeyDown(input)
        }
    }

    private mutating func handleIdleKeyDown(_ input: SwitcherKeyInput) -> SwitcherKeyResult {
        let pass = SwitcherKeyResult(swallow: false, command: nil)
        guard input.keyCode == kVK_Tab, input.modifiers.contains(trigger.modifier) else { return pass }
        var others = input.modifiers
        others.remove(trigger.modifier)
        others.remove(.shift)
        guard others.isEmpty else { return pass }
        isActive = true
        windowsExpanded = false
        swallowedDown.insert(input.keyCode)
        return SwitcherKeyResult(swallow: true, command: .open(reverse: input.modifiers.contains(.shift)))
    }

    private mutating func handleActiveKeyDown(_ input: SwitcherKeyInput) -> SwitcherKeyResult {
        swallowedDown.insert(input.keyCode)
        let repeating = input.isRepeat
        var command: SwitcherCommand?
        let expanded = windowsExpanded
        let shift = input.modifiers.contains(.shift)
        switch input.keyCode {
        case kVK_Tab:
            if expanded {
                command = shift ? .windowPrevious : .windowNext
            } else {
                command = shift ? .previous : .next
            }
        case kVK_RightArrow:
            command = .next
        case kVK_LeftArrow:
            command = .previous
        case kVK_DownArrow:
            command = expanded ? .windowNext : .expand
        case kVK_UpArrow:
            command = expanded ? .windowUp : .collapse
        case kVK_Return, kVK_ANSI_KeypadEnter:
            if !repeating { command = .commit }
        case kVK_Escape:
            if !repeating { command = expanded ? .collapse : .cancel }
        case kVK_Delete:
            // 展开态下关闭选中的窗口，应用这一级退出应用。
            if !repeating { command = expanded ? .closeWindow : .quit }
        case kVK_ForwardDelete:
            if !repeating, expanded { command = .closeWindow }
        default:
            if !repeating, let number = WindowBadge.number(forKeyCode: input.keyCode) {
                command = .number(number)
            } else if !repeating, let letter = Self.letter(forKeyCode: input.keyCode) { command = .letter(letter) }
        }
        if command == .commit || command == .cancel { isActive = false }
        return SwitcherKeyResult(swallow: true, command: command)
    }

    /// keyCode 到字母（ANSI 物理键位），和输入法无关。
    static func letter(forKeyCode code: Int) -> Character? {
        letterByKeyCode[code]
    }

    private static let letterByKeyCode: [Int: Character] = {
        let pairs: [(Int, Character)] = [
            (kVK_ANSI_A, "A"), (kVK_ANSI_B, "B"), (kVK_ANSI_C, "C"), (kVK_ANSI_D, "D"), (kVK_ANSI_E, "E"),
            (kVK_ANSI_F, "F"), (kVK_ANSI_G, "G"), (kVK_ANSI_H, "H"), (kVK_ANSI_I, "I"), (kVK_ANSI_J, "J"),
            (kVK_ANSI_K, "K"), (kVK_ANSI_L, "L"), (kVK_ANSI_M, "M"), (kVK_ANSI_N, "N"), (kVK_ANSI_O, "O"),
            (kVK_ANSI_P, "P"), (kVK_ANSI_Q, "Q"), (kVK_ANSI_R, "R"), (kVK_ANSI_S, "S"), (kVK_ANSI_T, "T"),
            (kVK_ANSI_U, "U"), (kVK_ANSI_V, "V"), (kVK_ANSI_W, "W"), (kVK_ANSI_X, "X"), (kVK_ANSI_Y, "Y"),
            (kVK_ANSI_Z, "Z"),
        ]
        return Dictionary(uniqueKeysWithValues: pairs)
    }()
}
