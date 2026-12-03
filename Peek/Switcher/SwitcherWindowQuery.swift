import AppKit
import ApplicationServices
import Foundation

// 窗口的辅助功能查询与切换。只用公开接口（kAX* 属性和 AXUIElementPerformAction），不用私有接口。
// 所有函数都在后台队列调用，绝不在主线程或事件监听回调里；每个元素都设了消息超时。行为见 docs/app-switcher-windows.md。

/// 一个窗口（或一个原生标签）的 AX 元素。AXUIElement 本身不是 Sendable，包一层让它能在队列之间传递：
/// 元素创建后只读，AX 调用本身线程安全，所以标记 @unchecked Sendable。用 `CFEqual` 判断是不是同一个窗口。
final class WindowRef: @unchecked Sendable, Equatable {
    let window: AXUIElement
    /// 原生标签的兜底方案：标签按钮，切换时对它 `kAXPressAction`。普通窗口为 nil。
    let tabButton: AXUIElement?

    init(window: AXUIElement, tabButton: AXUIElement? = nil) {
        self.window = window
        self.tabButton = tabButton
    }

    static func == (lhs: WindowRef, rhs: WindowRef) -> Bool {
        guard CFEqual(lhs.window, rhs.window) else { return false }
        switch (lhs.tabButton, rhs.tabButton) {
        case (nil, nil): return true
        case let (left?, right?): return CFEqual(left, right)
        default: return false
        }
    }
}

typealias SwitcherWindowItem = WindowItem<WindowRef>

enum WindowQuery {
    /// 单次 AX 消息的超时（秒）。无响应的应用最多拖这么久，不影响别的应用和主线程。
    static let timeout: Float = 0.2

    /// 已知用 macOS 原生标签、并且需要读 `AXTabGroup` 兜底的应用。
    /// 浏览器等自己画标签栏的应用也有 AXTabGroup，不能一概当窗口列。
    static let nativeTabBundleIDs: Set<String> = ["com.apple.Terminal", "com.mitchellh.ghostty", "com.apple.finder"]

    private static func attribute(_ element: AXUIElement, _ name: String) -> (value: CFTypeRef?, error: AXError) {
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(element, name as CFString, &value)
        return (value, error)
    }

    private static func string(_ element: AXUIElement, _ name: String) -> String? {
        attribute(element, name).value as? String
    }

    private static func bool(_ element: AXUIElement, _ name: String) -> Bool {
        (attribute(element, name).value as? Bool) ?? false
    }

    /// 查一个应用当前桌面（和全屏）的标准窗口，顺序为 AX 返回的顺序。出错、超时返回空。
    static func fetch(pid: Int32, allowsTabFallback: Bool) -> [WindowDescriptor<WindowRef>] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, timeout)
        let (value, error) = attribute(app, kAXWindowsAttribute)
        guard error == .success, let windows = value as? [AXUIElement] else { return [] }

        var result: [WindowDescriptor<WindowRef>] = []
        var standard: [AXUIElement] = []
        for window in windows {
            AXUIElementSetMessagingTimeout(window, timeout)
            let subrole = attribute(window, kAXSubroleAttribute)
            if subrole.error == .cannotComplete { break }  // 超时：这个应用卡住了，不再追问
            guard WindowFilter.isListed(subrole: subrole.value as? String) else { continue }
            standard.append(window)
            result.append(WindowDescriptor(
                key: WindowRef(window: window),
                title: string(window, kAXTitleAttribute) ?? "",
                isMinimized: bool(window, kAXMinimizedAttribute),
                isFullScreen: bool(window, "AXFullScreen")))
        }
        if allowsTabFallback, standard.count == 1, let tabs = tabItems(in: standard[0], base: result[0]) {
            return tabs
        }
        return result
    }

    /// 只有一个标准窗口、却带 ≥ 2 个标签按钮：把每个标签当作一项。
    private static func tabItems(
        in window: AXUIElement, base: WindowDescriptor<WindowRef>
    ) -> [WindowDescriptor<WindowRef>]? {
        guard let children = attribute(window, kAXChildrenAttribute).value as? [AXUIElement] else { return nil }
        for child in children where string(child, kAXRoleAttribute) == "AXTabGroup" {
            AXUIElementSetMessagingTimeout(child, timeout)
            guard let buttons = attribute(child, kAXChildrenAttribute).value as? [AXUIElement] else { continue }
            let tabs = buttons.filter { string($0, kAXRoleAttribute) == "AXRadioButton" }
            guard tabs.count >= 2 else { continue }
            return tabs.map { button in
                AXUIElementSetMessagingTimeout(button, timeout)
                return WindowDescriptor(
                    key: WindowRef(window: window, tabButton: button),
                    title: string(button, kAXTitleAttribute) ?? "",
                    isMinimized: base.isMinimized, isFullScreen: base.isFullScreen)
            }
        }
        return nil
    }
}

/// 切换时的辅助功能操作，都在后台队列里做。
enum WindowSwitchAX {
    /// 恢复（如果最小化）、拉到最前、设为主窗口，必要时按下标签按钮。
    static func raise(_ ref: WindowRef) {
        AXUIElementSetMessagingTimeout(ref.window, WindowQuery.timeout * 2)
        var flag: CFTypeRef?
        if AXUIElementCopyAttributeValue(ref.window, kAXMinimizedAttribute as CFString, &flag) == .success,
           (flag as? Bool) == true
        {
            AXUIElementSetAttributeValue(ref.window, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        }
        AXUIElementPerformAction(ref.window, kAXRaiseAction as CFString)
        AXUIElementSetAttributeValue(ref.window, kAXMainAttribute as CFString, kCFBooleanTrue)
        if let button = ref.tabButton {
            AXUIElementSetMessagingTimeout(button, WindowQuery.timeout * 2)
            AXUIElementPerformAction(button, kAXPressAction as CFString)
        }
    }

    /// 关闭窗口：按它的关闭按钮，等同于点红色按钮，应用有未保存内容会自己弹提示。
    /// 原生标签项：标签按钮自带关闭按钮就按它；没有就先切到该标签再按窗口的关闭按钮。
    /// 没有关闭按钮、按钮被禁用或调用失败返回 false。
    static func close(_ ref: WindowRef) -> Bool {
        AXUIElementSetMessagingTimeout(ref.window, WindowQuery.timeout * 2)
        if let tab = ref.tabButton {
            AXUIElementSetMessagingTimeout(tab, WindowQuery.timeout * 2)
            if let own = tabCloseButton(tab) { return press(own) }
            guard AXUIElementPerformAction(tab, kAXPressAction as CFString) == .success else { return false }
        }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(ref.window, kAXCloseButtonAttribute as CFString, &value) == .success,
              let raw = value, CFGetTypeID(raw) == AXUIElementGetTypeID()
        else { return false }
        // 类型已确认是 AXUIElement。
        let button = unsafeBitCast(raw, to: AXUIElement.self)
        return press(button)
    }

    private static func press(_ button: AXUIElement) -> Bool {
        AXUIElementSetMessagingTimeout(button, WindowQuery.timeout * 2)
        var enabled: CFTypeRef?
        if AXUIElementCopyAttributeValue(button, kAXEnabledAttribute as CFString, &enabled) == .success,
           (enabled as? Bool) == false
        {
            return false
        }
        return AXUIElementPerformAction(button, kAXPressAction as CFString) == .success
    }

    /// 标签按钮自己的关闭按钮子元素（`AXCloseButton`）。
    private static func tabCloseButton(_ tab: AXUIElement) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(tab, kAXChildrenAttribute as CFString, &value) == .success,
              let children = value as? [AXUIElement]
        else { return nil }
        for child in children {
            AXUIElementSetMessagingTimeout(child, WindowQuery.timeout * 2)
            var subrole: CFTypeRef?
            AXUIElementCopyAttributeValue(child, kAXSubroleAttribute as CFString, &subrole)
            var role: CFTypeRef?
            AXUIElementCopyAttributeValue(child, kAXRoleAttribute as CFString, &role)
            if (subrole as? String) == kAXCloseButtonSubrole as String || (role as? String) == "AXCloseButton" {
                return child
            }
        }
        return nil
    }

    /// 直接切到应用：窗口全部最小化时恢复 AX 列表里第一个（最近用过的）。
    static func restoreIfAllMinimized(pid: Int32) {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, WindowQuery.timeout * 2)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success,
              let windows = value as? [AXUIElement], !windows.isEmpty
        else { return }
        func isMinimized(_ window: AXUIElement) -> Bool {
            AXUIElementSetMessagingTimeout(window, WindowQuery.timeout * 2)
            var flag: CFTypeRef?
            guard AXUIElementCopyAttributeValue(window, kAXMinimizedAttribute as CFString, &flag) == .success
            else { return false }
            return (flag as? Bool) ?? false
        }
        guard windows.allSatisfy(isMinimized) else { return }
        AXUIElementSetAttributeValue(windows[0], kAXMinimizedAttribute as CFString, kCFBooleanFalse)
    }

    /// 通过辅助功能把应用设为前台，不依赖系统的协作式激活。
    static func setFrontmost(pid: Int32) {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, WindowQuery.timeout * 2)
        AXUIElementSetAttributeValue(app, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
    }
}

/// 后台并发查询。每个应用单独排队、单独回调，慢的或卡住的应用不会拖住别的应用。
final class WindowQueryService: Sendable {
    private let queue = DispatchQueue(label: "cc.yuntianyou.peek.switcher.ax", qos: .userInitiated, attributes: .concurrent)

    /// 在后台线程回调 `deliver`（调用方自己切回主线程）。
    func fetch(
        targets: [(pid: Int32, allowsTabFallback: Bool)],
        deliver: @escaping @Sendable (Int32, [WindowDescriptor<WindowRef>]) -> Void
    ) {
        for target in targets {
            queue.async {
                let result = WindowQuery.fetch(pid: target.pid, allowsTabFallback: target.allowsTabFallback)
                deliver(target.pid, result)
            }
        }
    }

    /// 在后台跑一段有结果的操作，结果在后台线程回调。
    func run(_ work: @escaping @Sendable () -> Bool, completion: @escaping @Sendable (Bool) -> Void) {
        queue.async { completion(work()) }
    }

    /// 在后台跑一段操作，完成后调用 `then`（后台线程）。
    func perform(_ work: @escaping @Sendable () -> Void, then: @escaping @Sendable () -> Void) {
        queue.async {
            work()
            then()
        }
    }
}
