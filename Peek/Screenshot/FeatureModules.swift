import Foundation
import Observation

/// 可开关的功能模块。关闭时不能留下任何痕迹：不注册快捷键、不碰需要授权的接口、菜单里不出现。
@MainActor
protocol FeatureModule: AnyObject {
    /// 稳定的模块 id，用作设置键的一部分（`modules.<id>.enabled`）。
    var id: String { get }
    func enable()
    func disable()
}

/// 管理所有功能模块的开关。后面加模块只需实现 `FeatureModule` 并放进 `modules`。
/// 可观察：面板底栏和设置页都读这里的开关状态，任何一处切换另一处立即跟着变。
@MainActor
@Observable
final class FeatureModules {
    static let shared = FeatureModules()

    @ObservationIgnored private let store: SettingsStore
    @ObservationIgnored let modules: [any FeatureModule]
    /// 已开启的模块 id，和设置里存的保持一致。
    private(set) var enabledIDs: Set<String>

    init(store: SettingsStore = SettingsStore(), modules: [any FeatureModule]? = nil) {
        self.store = store
        let modules = modules ?? [ScreenshotModule.shared, SwitcherModule.shared, FindCursorModule.shared]
        self.modules = modules
        self.enabledIDs = Set(modules.map(\.id).filter { store.isModuleEnabled($0) })
    }

    /// 应用启动时调用：已开启的模块启用，其余什么都不做。
    func applyAtLaunch() {
        for module in modules where enabledIDs.contains(module.id) { module.enable() }
    }

    func isEnabled(_ id: String) -> Bool { enabledIDs.contains(id) }

    /// 设置里切换开关：存下来并立刻启用或停用。
    func setEnabled(_ id: String, _ enabled: Bool) {
        store.setModule(id, enabled: enabled)
        if enabled { enabledIDs.insert(id) } else { enabledIDs.remove(id) }
        guard let module = modules.first(where: { $0.id == id }) else { return }
        if enabled { module.enable() } else { module.disable() }
    }
}
