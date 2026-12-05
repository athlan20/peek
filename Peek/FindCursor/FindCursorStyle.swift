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

/// 找鼠标动画的总时长（秒）。效果按自身节奏整体加速或放慢到这个时长。
enum FindCursorDuration {
    static let options: [Double] = [0.8, 1, 1.5, 2, 3, 5]
    static let `default`: Double = 1.5

    /// 不在可选项里的值取最接近的一项。
    static func nearest(_ seconds: Double) -> Double {
        options.min { abs($0 - seconds) < abs($1 - seconds) } ?? `default`
    }

    /// 菜单里显示的文字，如 `1.5 s`。
    static func label(_ seconds: Double) -> String {
        "\(seconds.formatted(.number.precision(.fractionLength(0...1)).locale(Locale(identifier: "en_US_POSIX")))) s"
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
