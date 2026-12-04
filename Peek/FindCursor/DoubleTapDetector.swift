import Foundation

/// 判断是不是“单独双击某个修饰键”（默认 ⌘，下面以 ⌘ 为例）。规则见 docs/find-cursor.md。
///
/// 一次“单击”= ⌘ 按下到松开不超过 `maxPress` 秒，期间没按别的键、没加别的修饰键。
/// 第一次松开到第二次按下不超过 `maxGap` 秒，第二次也是干净的单击，就判定为双击。
/// 按 ⌘C、⌘⇧ 之类的组合不会算进去。
struct DoubleTapDetector {
    var maxPress: TimeInterval = 0.3
    var maxGap: TimeInterval = 0.35

    private var commandDown = false
    private var pressedAt: TimeInterval?
    /// 这次按住期间按过别的键或别的修饰键。
    private var dirty = false
    /// 上一次干净单击松开的时间。
    private var lastTapUp: TimeInterval?

    /// 修饰键变化。`key`：目标修饰键是否按着；`others`：其他修饰键（含 Fn）是否有按着的。返回是否判定为双击。
    mutating func modifiersChanged(key command: Bool, others: Bool, time: TimeInterval) -> Bool {
        defer { commandDown = command }
        if others {
            dirty = true
            lastTapUp = nil
        }
        if command, !commandDown {
            // ⌘ 刚按下。
            if let up = lastTapUp, time - up > maxGap { lastTapUp = nil }
            pressedAt = time
            dirty = others
            return false
        }
        guard !command, commandDown else { return false }
        // ⌘ 刚松开。
        defer { pressedAt = nil }
        guard !dirty, let pressedAt, time - pressedAt <= maxPress else {
            lastTapUp = nil
            return false
        }
        if lastTapUp != nil {
            lastTapUp = nil
            return true
        }
        lastTapUp = time
        return false
    }

    /// 按了任何普通键：当前这次和之前的单击都作废。
    mutating func keyPressed() {
        dirty = true
        lastTapUp = nil
    }
}
