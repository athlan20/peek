import ApplicationServices
import CoreGraphics
import Foundation

/// 辅助功能权限。只查询，不弹系统提示；`register()` 才让系统把 Peek 登记到辅助功能列表。
enum AccessibilityPermission {
    static var isTrusted: Bool { AXIsProcessTrusted() }

    /// 弹系统的授权提示并把 Peek 加进辅助功能列表。
    static func register() {
        let key = "AXTrustedCheckOptionPrompt" as CFString
        let options = [key: kCFBooleanTrue as Any] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }
}

/// session 级键盘事件监听。回调挂在主线程 run loop 上，只做状态机判断，界面动作交给 `onCommand` 异步处理。
@MainActor
final class SwitcherEventTap {
    var machine: SwitcherKeyMachine
    /// 状态机给出命令后在下一个主线程循环里调用。
    var onCommand: ((SwitcherCommand) -> Void)?
    /// 监听被系统禁用后重新启用时调用（面板还开着时据此补上遗漏的修饰键松开）。
    var onReenabled: (() -> Void)?

    private var port: CFMachPort?
    private var source: CFRunLoopSource?

    init(trigger: SwitcherTrigger) {
        machine = SwitcherKeyMachine(trigger: trigger)
    }

    var isRunning: Bool { port != nil }

    /// 建立监听。没有权限或系统拒绝时返回 false。
    @discardableResult
    func start() -> Bool {
        guard port == nil else { return true }
        let mask: CGEventMask = (1 << CGEventType.keyDown.rawValue)
            | (1 << CGEventType.keyUp.rawValue)
            | (1 << CGEventType.flagsChanged.rawValue)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: mask, callback: switcherTapCallback, userInfo: refcon)
        else { return false }
        let runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        port = tap
        source = runLoopSource
        return true
    }

    /// 拆掉监听。
    func stop() {
        if let port { CGEvent.tapEnable(tap: port, enable: false) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let port { CFMachPortInvalidate(port) }
        port = nil
        source = nil
        machine.reset()
    }

    /// 事件被系统禁用时调用：重新启用。
    fileprivate func tapWasDisabled() {
        if let port { CGEvent.tapEnable(tap: port, enable: true) }
        onReenabled?()
    }

    /// 返回是否吞掉这个事件。
    fileprivate func handle(_ input: SwitcherKeyInput) -> Bool {
        let result = machine.handle(input)
        if let command = result.command {
            DispatchQueue.main.async { [weak self] in self?.onCommand?(command) }
        }
        return result.swallow
    }

    nonisolated static func modifiers(from flags: CGEventFlags) -> SwitcherModifiers {
        var result: SwitcherModifiers = []
        if flags.contains(.maskShift) { result.insert(.shift) }
        if flags.contains(.maskControl) { result.insert(.control) }
        if flags.contains(.maskAlternate) { result.insert(.option) }
        if flags.contains(.maskCommand) { result.insert(.command) }
        return result
    }
}

private func switcherTapCallback(
    _ proxy: CGEventTapProxy, _ type: CGEventType, _ event: CGEvent, _ refcon: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let refcon else { return Unmanaged.passUnretained(event) }
    let tap = Unmanaged<SwitcherEventTap>.fromOpaque(refcon).takeUnretainedValue()
    let kind: SwitcherKeyKind
    switch type {
    case .tapDisabledByTimeout, .tapDisabledByUserInput:
        MainActor.assumeIsolated { tap.tapWasDisabled() }
        return Unmanaged.passUnretained(event)
    case .keyDown: kind = .down
    case .keyUp: kind = .up
    case .flagsChanged: kind = .flagsChanged
    default: return Unmanaged.passUnretained(event)
    }
    let input = SwitcherKeyInput(
        kind: kind,
        keyCode: Int(event.getIntegerValueField(.keyboardEventKeycode)),
        modifiers: SwitcherEventTap.modifiers(from: event.flags),
        isRepeat: event.getIntegerValueField(.keyboardEventAutorepeat) != 0)
    let swallow = MainActor.assumeIsolated { tap.handle(input) }
    return swallow ? nil : Unmanaged.passUnretained(event)
}
