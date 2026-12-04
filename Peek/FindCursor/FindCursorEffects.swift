import AppKit
import QuartzCore

/// 一种光圈效果。坐标都是屏幕窗口内的点（原点左下）。
/// 图层的模型值是动画结束后的状态，并且整体透明；动画负责显示过程。
@MainActor
protocol CursorEffect: AnyObject {
    var duration: CFTimeInterval { get }
    /// 把图层加进 `root`（大小等于屏幕）。
    func install(in root: CALayer)
    /// 加动画。减弱动态效果时只淡入淡出。
    func start(at now: CFTimeInterval, reduceMotion: Bool)
    /// 每帧调用，指针当前位置。
    func move(to point: CGPoint, bounds: CGRect)
}

extension FindCursorStyle {
    @MainActor
    func makeEffect() -> CursorEffect {
        switch self {
        case .aurora: AuroraEffect()
        case .spotlight: SpotlightEffect()
        case .radar: RadarEffect()
        case .crosshair: CrosshairEffect()
        case .focus: FocusEffect()
        }
    }
}

// MARK: - 共用

private enum FX {
    static func circle(_ radius: CGFloat, center: CGPoint = .zero) -> CGPath {
        CGPath(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2),
               transform: nil)
    }

    static func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
        NSColor(srgbRed: r, green: g, blue: b, alpha: a).cgColor
    }

    static let white = color(1, 1, 1, 0.95)

    /// 描边图层，自带柔光阴影。
    static func stroke(_ color: CGColor, width: CGFloat, glow: CGColor? = nil, glowRadius: CGFloat = 8) -> CAShapeLayer {
        let layer = CAShapeLayer()
        layer.fillColor = nil
        layer.strokeColor = color
        layer.lineWidth = width
        layer.lineCap = .round
        layer.lineJoin = .round
        if let glow {
            layer.shadowColor = glow
            layer.shadowRadius = glowRadius
            layer.shadowOpacity = 1
            layer.shadowOffset = .zero
        }
        return layer
    }

    /// 整体淡入、停留、淡出。`keyTimes` 是淡入完成和开始淡出的比例。
    static func fade(_ layer: CALayer, now: CFTimeInterval, duration: CFTimeInterval,
                     fadeIn: Double = 0.08, fadeOut: Double = 0.68, peak: Float = 1) {
        let a = CAKeyframeAnimation(keyPath: "opacity")
        a.values = [0, peak, peak, 0]
        a.keyTimes = [0, NSNumber(value: fadeIn), NSNumber(value: fadeOut), 1]
        a.duration = duration
        a.beginTime = now
        layer.add(a, forKey: "fade")
    }

    static func spring(_ keyPath: String, from: Any, to: Any, now: CFTimeInterval, delay: CFTimeInterval = 0,
                       stiffness: CGFloat = 210, damping: CGFloat = 17, limit: CFTimeInterval = 1.5) -> CASpringAnimation {
        let a = CASpringAnimation(keyPath: keyPath)
        a.fromValue = from
        a.toValue = to
        a.mass = 1
        a.stiffness = stiffness
        a.damping = damping
        a.duration = min(a.settlingDuration, limit)
        a.beginTime = now + delay
        a.fillMode = .backwards
        return a
    }

    static func basic(_ keyPath: String, from: Any, to: Any, now: CFTimeInterval, delay: CFTimeInterval = 0,
                      duration: CFTimeInterval, timing: CAMediaTimingFunctionName = .easeOut) -> CABasicAnimation {
        let a = CABasicAnimation(keyPath: keyPath)
        a.fromValue = from
        a.toValue = to
        a.duration = duration
        a.beginTime = now + delay
        a.timingFunction = CAMediaTimingFunction(name: timing)
        a.fillMode = .backwards
        return a
    }
}

/// 以指针为原点的容器，子图层的路径都画在原点周围。
private func pointerContainer() -> CALayer {
    let layer = CALayer()
    layer.bounds = .zero
    layer.opacity = 0
    return layer
}

// MARK: - 极光环

/// 彩色渐变圆环带白色衬边和柔光，从大圈弹簧收缩到指针周围并旋转，落定后荡开两道波纹。
private final class AuroraEffect: CursorEffect {
    let duration: CFTimeInterval = 1.45
    private let startRadius: CGFloat = 150
    private let endRadius: CGFloat = 26
    private let canvas: CGFloat = 400

    private let container = pointerContainer()
    private let halo = CAGradientLayer()
    private let glow = FX.stroke(FX.color(0.85, 0.40, 1.0), width: 5, glow: FX.color(0.85, 0.40, 1.0), glowRadius: 12)
    private let base = FX.stroke(FX.white, width: 7.5, glow: FX.color(0, 0, 0, 0.25), glowRadius: 3)
    private let spectrum = CAGradientLayer()
    private let spectrumMask = FX.stroke(FX.color(0, 0, 0), width: 4)
    private let dot = CAShapeLayer()
    private let ripples = [0, 1].map { _ in FX.stroke(FX.white, width: 1.5, glow: FX.color(0.85, 0.40, 1.0), glowRadius: 4) }

    func install(in root: CALayer) {
        let side = endRadius * 2 + 70
        halo.type = .radial
        halo.colors = [FX.color(0.80, 0.45, 1, 0.30), FX.color(0.80, 0.45, 1, 0.10), FX.color(0.80, 0.45, 1, 0)]
        halo.locations = [0, 0.55, 1]
        halo.startPoint = CGPoint(x: 0.5, y: 0.5)
        halo.endPoint = CGPoint(x: 1, y: 1)
        halo.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        halo.position = .zero

        glow.opacity = 0.55
        glow.path = FX.circle(endRadius)
        base.path = FX.circle(endRadius)

        spectrum.type = .conic
        spectrum.colors = [
            FX.color(1.00, 0.62, 0.04), FX.color(1.00, 0.22, 0.37), FX.color(0.75, 0.35, 0.95),
            FX.color(0.04, 0.52, 1.00), FX.color(0.39, 0.82, 1.00), FX.color(1.00, 0.62, 0.04),
        ]
        spectrum.startPoint = CGPoint(x: 0.5, y: 0.5)
        spectrum.endPoint = CGPoint(x: 0.5, y: 0)
        spectrum.bounds = CGRect(x: 0, y: 0, width: canvas, height: canvas)
        spectrum.position = .zero
        spectrumMask.frame = spectrum.bounds
        spectrumMask.path = FX.circle(endRadius, center: canvasCenter)
        spectrum.mask = spectrumMask

        dot.fillColor = FX.color(1, 1, 1, 0.18)
        dot.path = FX.circle(endRadius - 6)
        for ripple in ripples {
            ripple.opacity = 0
            ripple.path = FX.circle(endRadius)
        }
        container.sublayers = [halo, glow, base, spectrum, dot] + ripples
        root.addSublayer(container)
    }

    private var canvasCenter: CGPoint { CGPoint(x: canvas / 2, y: canvas / 2) }

    func start(at now: CFTimeInterval, reduceMotion: Bool) {
        FX.fade(container, now: now, duration: duration, fadeIn: reduceMotion ? 0.18 : 0.08, fadeOut: 0.68)
        guard !reduceMotion else { return }
        for layer in [glow, base] {
            layer.add(FX.spring("path", from: FX.circle(startRadius), to: FX.circle(endRadius), now: now), forKey: "shrink")
        }
        spectrumMask.add(FX.spring("path", from: FX.circle(startRadius, center: canvasCenter),
                                   to: FX.circle(endRadius, center: canvasCenter), now: now), forKey: "shrink")
        spectrumMask.add(FX.basic("lineWidth", from: 7, to: 4, now: now, duration: 0.5), forKey: "thin")
        halo.add(FX.spring("transform.scale", from: 3.2, to: 1, now: now), forKey: "in")

        let spin = CABasicAnimation(keyPath: "transform.rotation.z")
        spin.fromValue = 0
        spin.toValue = -CGFloat.pi * 1.4
        spin.duration = duration
        spin.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.6, 0.35, 1)
        spin.beginTime = now
        spectrum.add(spin, forKey: "spin")

        for (index, ripple) in ripples.enumerated() {
            let grow = FX.basic("path", from: FX.circle(endRadius), to: FX.circle(78), now: 0, duration: 0.65)
            grow.beginTime = 0
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [0, 0.9, 0]
            fade.keyTimes = [0, 0.15, 1]
            let group = CAAnimationGroup()
            group.animations = [grow, fade]
            group.duration = 0.65
            group.beginTime = now + 0.42 + Double(index) * 0.17
            ripple.add(group, forKey: "ripple")
        }
    }

    func move(to point: CGPoint, bounds: CGRect) { container.position = point }
}

// MARK: - 聚光灯

/// 整块屏幕压暗，只在指针周围留一个亮孔；亮孔从很大弹簧收到指针周围，边缘一道细白环。
private final class SpotlightEffect: CursorEffect {
    let duration: CFTimeInterval = 1.7
    private let radius: CGFloat = 64

    private let dim = CALayer()
    private let hole = CAShapeLayer()
    private let container = pointerContainer()
    private let rim = FX.stroke(FX.color(1, 1, 1, 0.9), width: 2, glow: FX.color(1, 1, 1, 0.8), glowRadius: 10)

    func install(in root: CALayer) {
        dim.frame = root.bounds
        dim.backgroundColor = FX.color(0, 0, 0, 0.55)
        dim.opacity = 0
        // 遮罩是以指针为中心的大方块挖掉一个圆，跟着指针移动；缩放遮罩就是缩放亮孔。
        let extent = max(root.bounds.width, root.bounds.height) * 2
        hole.bounds = CGRect(x: -extent, y: -extent, width: extent * 2, height: extent * 2)
        let path = CGMutablePath()
        path.addRect(hole.bounds)
        path.addPath(FX.circle(radius))
        hole.path = path
        hole.fillRule = .evenOdd
        hole.fillColor = FX.color(0, 0, 0)
        dim.mask = hole

        rim.path = FX.circle(radius)
        container.addSublayer(rim)
        root.addSublayer(dim)
        root.addSublayer(container)
    }

    func start(at now: CFTimeInterval, reduceMotion: Bool) {
        FX.fade(dim, now: now, duration: duration, fadeIn: 0.12, fadeOut: 0.7)
        FX.fade(container, now: now, duration: duration, fadeIn: 0.2, fadeOut: 0.7)
        guard !reduceMotion else { return }
        hole.add(FX.spring("transform.scale", from: 7, to: 1, now: now, stiffness: 170, damping: 18), forKey: "close")
        rim.add(FX.spring("path", from: FX.circle(radius * 7), to: FX.circle(radius), now: now,
                          stiffness: 170, damping: 18), forKey: "close")
    }

    func move(to point: CGPoint, bounds: CGRect) {
        hole.position = point
        container.position = point
    }
}

// MARK: - 雷达

/// 指针处一个发光的点，三道声纳波纹依次向外扩散，扩散两轮。
private final class RadarEffect: CursorEffect {
    let duration: CFTimeInterval = 1.6
    private static let tint = FX.color(0.25, 0.85, 1.0)

    private let container = pointerContainer()
    private let core = CAShapeLayer()
    private let rings = (0..<6).map { _ in FX.stroke(RadarEffect.tint, width: 2.5, glow: RadarEffect.tint, glowRadius: 6) }
    private let still = FX.stroke(FX.white, width: 3, glow: RadarEffect.tint, glowRadius: 8)

    func install(in root: CALayer) {
        core.path = FX.circle(6)
        core.fillColor = FX.white
        core.shadowColor = Self.tint
        core.shadowRadius = 10
        core.shadowOpacity = 1
        core.shadowOffset = .zero
        for ring in rings {
            ring.opacity = 0
            ring.path = FX.circle(120)
        }
        still.path = FX.circle(30)
        still.opacity = 0
        container.sublayers = rings + [still, core]
        root.addSublayer(container)
    }

    func start(at now: CFTimeInterval, reduceMotion: Bool) {
        FX.fade(container, now: now, duration: duration, fadeIn: 0.05, fadeOut: 0.8)
        let beat = CAKeyframeAnimation(keyPath: "transform.scale")
        beat.values = [0.4, 1.5, 1, 1.3, 1]
        beat.keyTimes = [0, 0.12, 0.3, 0.45, 0.65]
        beat.duration = duration
        beat.beginTime = now
        guard !reduceMotion else {
            still.opacity = 1
            return
        }
        core.add(beat, forKey: "beat")
        for (index, ring) in rings.enumerated() {
            let grow = FX.basic("path", from: FX.circle(8), to: FX.circle(120), now: 0, duration: 0.9)
            grow.beginTime = 0
            let width = FX.basic("lineWidth", from: 4, to: 0.8, now: 0, duration: 0.9)
            width.beginTime = 0
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [0, 1, 0]
            fade.keyTimes = [0, 0.1, 1]
            let group = CAAnimationGroup()
            group.animations = [grow, width, fade]
            group.duration = 0.9
            // 两轮，每轮三道，间隔 0.18 秒。
            group.beginTime = now + Double(index % 3) * 0.18 + Double(index / 3) * 0.6
            ring.add(group, forKey: "ring")
        }
    }

    func move(to point: CGPoint, bounds: CGRect) { container.position = point }
}

// MARK: - 十字准星

/// 四条线从屏幕四边射向指针，在指针外留一个小空隙，中间一个小圆收拢锁定。大屏上最好找。
private final class CrosshairEffect: CursorEffect {
    let duration: CFTimeInterval = 1.4
    private static let tint = FX.color(1.0, 0.30, 0.45)
    private let gap: CGFloat = 22

    private let lines = (0..<4).map { _ in FX.stroke(FX.white, width: 2, glow: CrosshairEffect.tint, glowRadius: 6) }
    private let container = pointerContainer()
    private let ring = FX.stroke(CrosshairEffect.tint, width: 2.5, glow: CrosshairEffect.tint, glowRadius: 8)
    private let ringBase = FX.stroke(FX.white, width: 5)
    private let group = CALayer()

    func install(in root: CALayer) {
        group.frame = root.bounds
        group.opacity = 0
        group.sublayers = lines
        ring.path = FX.circle(gap - 6)
        ringBase.path = FX.circle(gap - 6)
        container.sublayers = [ringBase, ring]
        root.addSublayer(group)
        root.addSublayer(container)
    }

    func start(at now: CFTimeInterval, reduceMotion: Bool) {
        FX.fade(group, now: now, duration: duration, fadeIn: 0.05, fadeOut: 0.6)
        FX.fade(container, now: now, duration: duration, fadeIn: 0.25, fadeOut: 0.65)
        guard !reduceMotion else { return }
        for line in lines {
            line.add(FX.basic("strokeEnd", from: 0, to: 1, now: now, duration: 0.42), forKey: "shoot")
        }
        let lock = FX.spring("transform.scale", from: 2.4, to: 1, now: now, delay: 0.3, stiffness: 260, damping: 14)
        container.add(lock, forKey: "lock")
    }

    func move(to point: CGPoint, bounds: CGRect) {
        container.position = point
        // 每条线从屏幕边缘画向指针（strokeEnd 动画从边缘开始）。
        let ends: [(CGPoint, CGPoint)] = [
            (CGPoint(x: bounds.minX, y: point.y), CGPoint(x: point.x - gap, y: point.y)),
            (CGPoint(x: bounds.maxX, y: point.y), CGPoint(x: point.x + gap, y: point.y)),
            (CGPoint(x: point.x, y: bounds.maxY), CGPoint(x: point.x, y: point.y + gap)),
            (CGPoint(x: point.x, y: bounds.minY), CGPoint(x: point.x, y: point.y - gap)),
        ]
        for (line, (from, to)) in zip(lines, ends) {
            let path = CGMutablePath()
            path.move(to: from)
            path.addLine(to: to)
            line.path = path
        }
    }
}

// MARK: - 对焦框

/// 四个直角从远处旋转着合拢到指针周围，落定后“咔”地一下锁定（轻微放大回弹 + 闪白）。
private final class FocusEffect: CursorEffect {
    let duration: CFTimeInterval = 1.4
    private static let tint = FX.color(1.0, 0.78, 0.12)
    private let near: CGFloat = 24
    private let far: CGFloat = 140
    private let arm: CGFloat = 13

    private let container = pointerContainer()
    private let spinner = CALayer()
    private let corners: [(CAShapeLayer, CAShapeLayer, CGFloat, CGFloat)] = [(-1, 1), (1, 1), (1, -1), (-1, -1)].map {
        (FX.stroke(FX.color(0, 0, 0, 0.35), width: 6), FX.stroke(FocusEffect.tint, width: 3.5, glow: FocusEffect.tint, glowRadius: 7),
         CGFloat($0.0), CGFloat($0.1))
    }
    private let flash = CAShapeLayer()

    func install(in root: CALayer) {
        spinner.bounds = .zero
        for (shadow, corner, sx, sy) in corners {
            let path = CGMutablePath()
            path.move(to: CGPoint(x: 0, y: -sy * arm))
            path.addLine(to: .zero)
            path.addLine(to: CGPoint(x: -sx * arm, y: 0))
            for layer in [shadow, corner] {
                layer.path = path
                layer.position = CGPoint(x: sx * near, y: sy * near)
                spinner.addSublayer(layer)
            }
        }
        flash.path = CGPath(roundedRect: CGRect(x: -near, y: -near, width: near * 2, height: near * 2),
                            cornerWidth: 6, cornerHeight: 6, transform: nil)
        flash.fillColor = FX.color(1, 0.85, 0.3, 0.35)
        flash.opacity = 0
        container.sublayers = [flash, spinner]
        root.addSublayer(container)
    }

    func start(at now: CFTimeInterval, reduceMotion: Bool) {
        FX.fade(container, now: now, duration: duration, fadeIn: 0.06, fadeOut: 0.7)
        guard !reduceMotion else { return }
        for (shadow, corner, sx, sy) in corners {
            for layer in [shadow, corner] {
                layer.add(FX.spring("position", from: NSValue(point: CGPoint(x: sx * far, y: sy * far)),
                                    to: NSValue(point: CGPoint(x: sx * near, y: sy * near)), now: now,
                                    stiffness: 230, damping: 19), forKey: "close")
            }
        }
        spinner.add(FX.spring("transform.rotation.z", from: CGFloat.pi / 2, to: 0, now: now,
                              stiffness: 230, damping: 19), forKey: "spin")

        // 锁定：放大回弹一下，中间闪一下。
        let pop = CAKeyframeAnimation(keyPath: "transform.scale")
        pop.values = [1, 1.18, 0.96, 1]
        pop.keyTimes = [0, 0.35, 0.7, 1]
        pop.duration = 0.32
        pop.beginTime = now + 0.5
        container.add(pop, forKey: "pop")
        let blink = CAKeyframeAnimation(keyPath: "opacity")
        blink.values = [0, 1, 0]
        blink.keyTimes = [0, 0.25, 1]
        blink.duration = 0.4
        blink.beginTime = now + 0.5
        flash.add(blink, forKey: "blink")
    }

    func move(to point: CGPoint, bounds: CGRect) { container.position = point }
}
