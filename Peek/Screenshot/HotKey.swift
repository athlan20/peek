import AppKit
import Carbon.HIToolbox
import Foundation

/// 全局快捷键组合。`modifiers` 是 Carbon 掩码（cmdKey、shiftKey、optionKey、controlKey）。
struct KeyCombo: Equatable {
    var keyCode: UInt32
    var modifiers: UInt32

    /// 截图默认快捷键 ⌘⇧2。
    static let screenshotDefault = KeyCombo(keyCode: UInt32(kVK_ANSI_2), modifiers: UInt32(cmdKey | shiftKey))

    /// 找鼠标默认快捷键 ⌃⌥⌘M（系统和常见应用都不占用）。
    static let findCursorDefault = KeyCombo(
        keyCode: UInt32(kVK_ANSI_M), modifiers: UInt32(controlKey | optionKey | cmdKey))

    private static let allModifiers = UInt32(cmdKey | shiftKey | optionKey | controlKey)

    /// 至少含 ⌘、⌃、⌥ 之一（单独的 Shift 或无修饰键容易误触，也会吞掉正常输入）。
    var isValid: Bool {
        keyCode < 128 && modifiers & ~Self.allModifiers == 0
            && modifiers & UInt32(cmdKey | controlKey | optionKey) != 0
    }

    /// 从 AppKit 事件修饰键转成 Carbon 掩码。
    static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var m: UInt32 = 0
        if flags.contains(.command) { m |= UInt32(cmdKey) }
        if flags.contains(.shift) { m |= UInt32(shiftKey) }
        if flags.contains(.option) { m |= UInt32(optionKey) }
        if flags.contains(.control) { m |= UInt32(controlKey) }
        return m
    }

    var modifierFlags: NSEvent.ModifierFlags {
        var f: NSEvent.ModifierFlags = []
        if modifiers & UInt32(cmdKey) != 0 { f.insert(.command) }
        if modifiers & UInt32(shiftKey) != 0 { f.insert(.shift) }
        if modifiers & UInt32(optionKey) != 0 { f.insert(.option) }
        if modifiers & UInt32(controlKey) != 0 { f.insert(.control) }
        return f
    }

    /// 如 `⌘⇧2`，修饰键顺序遵循 macOS 习惯 ⌃⌥⇧⌘。
    var displayString: String {
        var s = ""
        if modifiers & UInt32(controlKey) != 0 { s += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { s += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { s += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { s += "⌘" }
        return s + (Self.keyNames[keyCode] ?? "#\(keyCode)")
    }

    /// 用于菜单项显示的单字符按键，没有可显示字符时为空。
    var menuKeyEquivalent: String {
        guard let name = Self.keyNames[keyCode], name.count == 1 else { return "" }
        return name.lowercased()
    }

    private static let keyNames: [UInt32: String] = {
        let pairs: [(Int, String)] = [
            (kVK_ANSI_A, "A"), (kVK_ANSI_B, "B"), (kVK_ANSI_C, "C"), (kVK_ANSI_D, "D"), (kVK_ANSI_E, "E"),
            (kVK_ANSI_F, "F"), (kVK_ANSI_G, "G"), (kVK_ANSI_H, "H"), (kVK_ANSI_I, "I"), (kVK_ANSI_J, "J"),
            (kVK_ANSI_K, "K"), (kVK_ANSI_L, "L"), (kVK_ANSI_M, "M"), (kVK_ANSI_N, "N"), (kVK_ANSI_O, "O"),
            (kVK_ANSI_P, "P"), (kVK_ANSI_Q, "Q"), (kVK_ANSI_R, "R"), (kVK_ANSI_S, "S"), (kVK_ANSI_T, "T"),
            (kVK_ANSI_U, "U"), (kVK_ANSI_V, "V"), (kVK_ANSI_W, "W"), (kVK_ANSI_X, "X"), (kVK_ANSI_Y, "Y"),
            (kVK_ANSI_Z, "Z"),
            (kVK_ANSI_0, "0"), (kVK_ANSI_1, "1"), (kVK_ANSI_2, "2"), (kVK_ANSI_3, "3"), (kVK_ANSI_4, "4"),
            (kVK_ANSI_5, "5"), (kVK_ANSI_6, "6"), (kVK_ANSI_7, "7"), (kVK_ANSI_8, "8"), (kVK_ANSI_9, "9"),
            (kVK_ANSI_Minus, "-"), (kVK_ANSI_Equal, "="), (kVK_ANSI_LeftBracket, "["), (kVK_ANSI_RightBracket, "]"),
            (kVK_ANSI_Semicolon, ";"), (kVK_ANSI_Quote, "'"), (kVK_ANSI_Comma, ","), (kVK_ANSI_Period, "."),
            (kVK_ANSI_Slash, "/"), (kVK_ANSI_Backslash, "\\"), (kVK_ANSI_Grave, "`"),
            (kVK_Space, "Space"), (kVK_Return, "↩"), (kVK_Tab, "⇥"), (kVK_Delete, "⌫"),
            (kVK_LeftArrow, "←"), (kVK_RightArrow, "→"), (kVK_UpArrow, "↑"), (kVK_DownArrow, "↓"),
            (kVK_F1, "F1"), (kVK_F2, "F2"), (kVK_F3, "F3"), (kVK_F4, "F4"), (kVK_F5, "F5"), (kVK_F6, "F6"),
            (kVK_F7, "F7"), (kVK_F8, "F8"), (kVK_F9, "F9"), (kVK_F10, "F10"), (kVK_F11, "F11"), (kVK_F12, "F12"),
        ]
        return Dictionary(uniqueKeysWithValues: pairs.map { (UInt32($0.0), $0.1) })
    }()
}

/// 全局快捷键的用途。每个用途最多一个快捷键，Carbon 注册 id 用 rawValue。
enum HotKeySlot: UInt32, CaseIterable {
    case screenshot = 1
    case findCursor = 2
}

/// 全局快捷键注册（Carbon `RegisterEventHotKey`）。不需要辅助功能权限。
/// 每个 `HotKeySlot` 各管一个快捷键；回调在主线程。
@MainActor
final class HotKeyCenter {
    static let shared = HotKeyCenter()

    private var hotKeyRefs: [HotKeySlot: EventHotKeyRef] = [:]
    private var handlerRef: EventHandlerRef?
    private var combos: [HotKeySlot: KeyCombo] = [:]
    private var handlers: [HotKeySlot: () -> Void] = [:]

    private init() {}

    func current(_ slot: HotKeySlot) -> KeyCombo? { combos[slot] }

    fileprivate func fire(id: UInt32) {
        guard let slot = HotKeySlot(rawValue: id) else { return }
        handlers[slot]?()
    }

    /// 注册（先注销这个用途旧的）。失败（被占用等）返回 false，并尽量恢复旧快捷键。
    @discardableResult
    func register(_ combo: KeyCombo, for slot: HotKeySlot, onFire: @escaping () -> Void) -> Bool {
        let previous = combos[slot]
        let previousHandler = handlers[slot]
        unregister(slot)
        if install(combo, slot: slot) {
            handlers[slot] = onFire
            return true
        }
        if let previous, install(previous, slot: slot) { handlers[slot] = previousHandler }
        return false
    }

    func unregister(_ slot: HotKeySlot) {
        if let ref = hotKeyRefs[slot] { UnregisterEventHotKey(ref) }
        hotKeyRefs[slot] = nil
        combos[slot] = nil
        handlers[slot] = nil
    }

    private func install(_ combo: KeyCombo, slot: HotKeySlot) -> Bool {
        guard combo.isValid else { return false }
        if handlerRef == nil {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            let status = InstallEventHandler(GetApplicationEventTarget(), hotKeyHandler, 1, &spec, nil, &handlerRef)
            guard status == noErr else { return false }
        }
        let id = EventHotKeyID(signature: OSType(0x5045_454B), id: slot.rawValue)  // 'PEEK'
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(combo.keyCode, combo.modifiers, id, GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else { return false }
        hotKeyRefs[slot] = ref
        combos[slot] = combo
        return true
    }
}

private let hotKeyHandler: EventHandlerUPP = { _, event, _ in
    var hotKeyID = EventHotKeyID()
    let status = GetEventParameter(
        event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
        MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
    guard status == noErr else { return status }
    let id = hotKeyID.id
    MainActor.assumeIsolated { HotKeyCenter.shared.fire(id: id) }
    return noErr
}
