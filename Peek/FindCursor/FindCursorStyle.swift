import AppKit
import SwiftUI

/// 找鼠标的光圈效果。rawValue 存进设置，发布后不要改。
enum FindCursorStyle: String, CaseIterable, Identifiable {
    case aurora
    case spotlight
    case radar
    case crosshair
    case focus

    static let `default` = FindCursorStyle.aurora

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .aurora: "Aurora"
        case .spotlight: "Spotlight"
        case .radar: "Radar"
        case .crosshair: "Crosshair"
        case .focus: "Focus"
        }
    }
}

/// 双击哪个修饰键触发找鼠标。rawValue 存进设置，发布后不要改。
enum DoubleTapKey: String, CaseIterable, Identifiable {
    case command
    case option
    case control
    case shift
    case off

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .command: "⌘"
        case .option: "⌥"
        case .control: "⌃"
        case .shift: "⇧"
        case .off: ""
        }
    }

    /// 对应的修饰键标志；`off` 为空。
    var flag: NSEvent.ModifierFlags {
        switch self {
        case .command: .command
        case .option: .option
        case .control: .control
        case .shift: .shift
        case .off: []
        }
    }
}
