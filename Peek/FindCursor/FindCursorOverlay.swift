import AppKit
import QuartzCore

/// 指针周围的光圈。一个跟着指针走的透明小窗，不接收鼠标、不抢焦点，在所有桌面和全屏应用上方。
///
/// 动画全部交给 Core Animation（GPU 合成）：
/// 1. 彩色渐变圆环带白色衬边和柔光，从大圈弹簧收缩到指针周围，同时缓慢旋转；
/// 2. 落定后向外荡开两道细波纹；
/// 3. 最后整体淡出。
/// 系统开了「减弱动态效果」时不收缩、不旋转、不荡波纹，只淡入淡出。
@MainActor
final class FindCursorOverlay {
    static let duration: CFTimeInterval = 1.45

    private static let startRadius: CGFloat = 150
    private static let endRadius: CGFloat = 26
    private static let rippleRadius: CGFloat = 78
    private static let side: CGFloat = startRadius * 2 + 60

    private var window: NSPanel?
    private let root = CALayer()
    private let halo = CAGradientLayer()
    private let glow = CAShapeLayer()
    private let base = CAShapeLayer()
    private let spectrum = CAGradientLayer()
    private let spectrumMask = CAShapeLayer()
    private let dot = CAShapeLayer()
    private let ripples = [CAShapeLayer(), CAShapeLayer()]

    private var followTimer: Timer?
    private var endsAt: CFTimeInterval = 0

    /// 显示（进行中就从头再来）。
    func show() {
        let panel = window ?? makeWindow()
        follow()
        panel.orderFrontRegardless()
        applyScale(panel.backingScaleFactor)
        animate(reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)

        followTimer?.invalidate()
        let timer = Timer(timeInterval: 1.0 / 120.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.follow() }
        }
        RunLoop.main.add(timer, forMode: .common)
        followTimer = timer
    }

    func close() {
        followTimer?.invalidate()
        followTimer = nil
        root.removeAllAnimationsRecursively()
        window?.orderOut(nil)
    }

    private func follow() {
        guard let window else { return }
        if CACurrentMediaTime() >= endsAt {
            close()
            return
        }
        let p = NSEvent.mouseLocation
        window.setFrameOrigin(NSPoint(x: round(p.x - Self.side / 2), y: round(p.y - Self.side / 2)))
    }

    // MARK: - 图层

    private static let spectrumColors: [CGColor] = [
        NSColor(srgbRed: 1.00, green: 0.62, blue: 0.04, alpha: 1),  // 橙
        NSColor(srgbRed: 1.00, green: 0.22, blue: 0.37, alpha: 1),  // 玫红
        NSColor(srgbRed: 0.75, green: 0.35, blue: 0.95, alpha: 1),  // 紫
        NSColor(srgbRed: 0.04, green: 0.52, blue: 1.00, alpha: 1),  // 蓝
        NSColor(srgbRed: 0.39, green: 0.82, blue: 1.00, alpha: 1),  // 青
        NSColor(srgbRed: 1.00, green: 0.62, blue: 0.04, alpha: 1),  // 回到橙，接缝无断层
    ].map(\.cgColor)

    private static let glowColor = NSColor(srgbRed: 0.85, green: 0.40, blue: 1.0, alpha: 1).cgColor

    private func makeWindow() -> NSPanel {
        let frame = NSRect(x: 0, y: 0, width: Self.side, height: Self.side)
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isReleasedWhenClosed = false

        let view = NSView(frame: frame)
        view.wantsLayer = true
        panel.contentView = view
        view.layer?.addSublayer(root)
        buildLayers(in: frame)
        window = panel
        return panel
    }

    private func buildLayers(in bounds: CGRect) {
        root.frame = bounds
        let center = CGPoint(x: bounds.midX, y: bounds.midY)

        // 柔和的径向光晕，给圆环一个“发光”的底。
        let haloSide = Self.endRadius * 2 + 70
        halo.type = .radial
        halo.colors = [
            NSColor(srgbRed: 0.80, green: 0.45, blue: 1.0, alpha: 0.30).cgColor,
            NSColor(srgbRed: 0.80, green: 0.45, blue: 1.0, alpha: 0.10).cgColor,
            NSColor(srgbRed: 0.80, green: 0.45, blue: 1.0, alpha: 0).cgColor,
        ]
        halo.locations = [0, 0.55, 1]
        halo.startPoint = CGPoint(x: 0.5, y: 0.5)
        halo.endPoint = CGPoint(x: 1, y: 1)
        halo.bounds = CGRect(x: 0, y: 0, width: haloSide, height: haloSide)
        halo.position = center

        // 外发光：一道带阴影的粗描边，模糊后成为柔光。
        glow.fillColor = nil
        glow.strokeColor = Self.glowColor
        glow.lineWidth = 5
        glow.opacity = 0.55
        glow.shadowColor = Self.glowColor
        glow.shadowRadius = 12
        glow.shadowOpacity = 1
        glow.shadowOffset = .zero

        // 白色衬边：任何背景上圆环轮廓都清楚。
        base.fillColor = nil
        base.strokeColor = NSColor.white.withAlphaComponent(0.92).cgColor
        base.lineWidth = 7.5
        base.shadowColor = NSColor.black.cgColor
        base.shadowOpacity = 0.25
        base.shadowRadius = 3
        base.shadowOffset = .zero

        // 彩色锥形渐变，用圆环形状做遮罩。
        spectrum.type = .conic
        spectrum.colors = Self.spectrumColors
        spectrum.startPoint = CGPoint(x: 0.5, y: 0.5)
        spectrum.endPoint = CGPoint(x: 0.5, y: 0)
        spectrum.frame = bounds
        spectrumMask.fillColor = nil
        spectrumMask.strokeColor = NSColor.black.cgColor
        spectrumMask.lineWidth = 4
        spectrumMask.frame = bounds
        spectrum.mask = spectrumMask

        // 中心一个半透明的小亮点，指明指针尖所在。
        dot.fillColor = NSColor.white.withAlphaComponent(0.18).cgColor
        dot.path = Self.circle(center, radius: Self.endRadius - 6)

        for ripple in ripples {
            ripple.fillColor = nil
            ripple.strokeColor = NSColor.white.withAlphaComponent(0.85).cgColor
            ripple.lineWidth = 1.5
            ripple.shadowColor = Self.glowColor
            ripple.shadowRadius = 4
            ripple.shadowOpacity = 0.8
            ripple.shadowOffset = .zero
            ripple.opacity = 0
        }

        for layer in [glow, base, spectrumMask] as [CAShapeLayer] {
            layer.path = Self.circle(center, radius: Self.endRadius)
        }
        for layer in [glow, base] as [CALayer] { layer.frame = bounds }
        for ripple in ripples { ripple.frame = bounds }
        dot.frame = bounds

        root.sublayers = [halo, glow, base, spectrum, dot] + ripples
        root.opacity = 0
    }

    private func applyScale(_ scale: CGFloat) {
        func walk(_ layer: CALayer) {
            layer.contentsScale = scale
            layer.sublayers?.forEach(walk)
            if let mask = layer.mask { walk(mask) }
        }
        walk(root)
    }

    // MARK: - 动画

    private static func circle(_ center: CGPoint, radius: CGFloat) -> CGPath {
        CGPath(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2),
               transform: nil)
    }

    private func animate(reduceMotion: Bool) {
        root.removeAllAnimationsRecursively()
        let now = CACurrentMediaTime()
        endsAt = now + Self.duration
        let center = CGPoint(x: root.bounds.midX, y: root.bounds.midY)
        let small = Self.circle(center, radius: Self.endRadius)

        // 整体：快速淡入，结尾淡出。最终停在透明。
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [0, 1, 1, 0]
        fade.keyTimes = reduceMotion ? [0, 0.18, 0.7, 1] : [0, 0.08, 0.68, 1]
        fade.duration = Self.duration
        fade.beginTime = now
        root.add(fade, forKey: "fade")

        guard !reduceMotion else { return }

        // 圆环从大圈弹簧收缩到指针周围（带一点回弹）。
        let big = Self.circle(center, radius: Self.startRadius)
        for layer in [glow, base, spectrumMask] {
            let shrink = CASpringAnimation(keyPath: "path")
            shrink.fromValue = big
            shrink.toValue = small
            shrink.mass = 1
            shrink.stiffness = 210
            shrink.damping = 17
            shrink.initialVelocity = 0
            shrink.duration = min(shrink.settlingDuration, Self.duration)
            shrink.beginTime = now
            shrink.fillMode = .backwards
            layer.add(shrink, forKey: "shrink")
        }

        // 收缩时线条略粗，落定后变细，显得更有张力。
        let thin = CABasicAnimation(keyPath: "lineWidth")
        thin.fromValue = 7
        thin.toValue = 4
        thin.duration = 0.5
        thin.timingFunction = CAMediaTimingFunction(name: .easeOut)
        thin.beginTime = now
        spectrumMask.add(thin, forKey: "thin")

        let haloIn = CASpringAnimation(keyPath: "transform.scale")
        haloIn.fromValue = 3.2
        haloIn.toValue = 1
        haloIn.stiffness = 210
        haloIn.damping = 17
        haloIn.duration = min(haloIn.settlingDuration, Self.duration)
        haloIn.beginTime = now
        haloIn.fillMode = .backwards
        halo.add(haloIn, forKey: "haloIn")

        // 渐变缓慢旋转，色彩在环上流动。
        let spin = CABasicAnimation(keyPath: "transform.rotation.z")
        spin.fromValue = 0
        spin.toValue = -CGFloat.pi * 1.4
        spin.duration = Self.duration
        spin.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.6, 0.35, 1)
        spin.beginTime = now
        spectrum.add(spin, forKey: "spin")

        // 落定后荡开两道波纹。
        let large = Self.circle(center, radius: Self.rippleRadius)
        for (index, ripple) in ripples.enumerated() {
            let start = now + 0.42 + Double(index) * 0.17
            let grow = CABasicAnimation(keyPath: "path")
            grow.fromValue = small
            grow.toValue = large
            grow.timingFunction = CAMediaTimingFunction(name: .easeOut)
            let fadeOut = CAKeyframeAnimation(keyPath: "opacity")
            fadeOut.values = [0, 0.9, 0]
            fadeOut.keyTimes = [0, 0.15, 1]
            let group = CAAnimationGroup()
            group.animations = [grow, fadeOut]
            group.duration = 0.65
            group.beginTime = start
            ripple.add(group, forKey: "ripple")
        }
    }
}

private extension CALayer {
    func removeAllAnimationsRecursively() {
        removeAllAnimations()
        mask?.removeAllAnimationsRecursively()
        sublayers?.forEach { $0.removeAllAnimationsRecursively() }
    }
}
