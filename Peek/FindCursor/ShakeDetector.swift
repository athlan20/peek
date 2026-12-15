import CoreGraphics
import Foundation

/// 判断鼠标是不是在被快速左右晃动。只看水平方向，规则见 docs/find-cursor.md。
///
/// 每次鼠标移动喂一个点（全局坐标、时间秒）。一段同方向的移动超过 `minSegment` 才算一“笔”，
/// 方向反转时记一次折返；`window` 秒内折返满 `reversalsNeeded` 次且累计水平距离达到
/// `minTotalDistance` 判定为晃动。判定后进入 `cooldown`，期间不再触发，免得一次晃动亮好几回。
struct ShakeDetector {
    var minSegment: CGFloat = 100
    var reversalsNeeded = 4
    var minTotalDistance: CGFloat = 800
    var window: TimeInterval = 0.5
    var cooldown: TimeInterval = 1.0

    private var lastX: CGFloat?
    private var direction: CGFloat = 0
    private var segment: CGFloat = 0
    private var reversals: [(time: TimeInterval, distance: CGFloat)] = []
    private var quietUntil: TimeInterval = -.infinity

    /// 喂一个点，返回这次是否判定为晃动。
    mutating func feed(x: CGFloat, time: TimeInterval) -> Bool {
        defer { lastX = x }
        guard let lastX else { return false }
        let dx = x - lastX
        guard abs(dx) >= 1 else { return false }
        let sign: CGFloat = dx > 0 ? 1 : -1

        if sign == direction {
            segment += abs(dx)
        } else {
            // 反向：上一笔够长才算一次折返。
            if direction != 0, segment >= minSegment {
                reversals.append((time: time, distance: segment))
            }
            direction = sign
            segment = abs(dx)
        }

        reversals.removeAll { time - $0.time > window }
        let totalDistance = reversals.reduce(CGFloat(0)) { $0 + $1.distance }
        guard time >= quietUntil, reversals.count >= reversalsNeeded, totalDistance >= minTotalDistance else {
            return false
        }
        reset()
        quietUntil = time + cooldown
        return true
    }

    mutating func reset() {
        direction = 0
        segment = 0
        reversals.removeAll()
    }
}
