import Foundation

/// 可开关的功能模块。关闭时不能留下任何痕迹：不注册快捷键、不碰需要授权的接口、菜单里不出现。
@MainActor
protocol FeatureModule: AnyObject {
    /// 稳定的模块 id，用作设置键的一部分（`modules.<id>.enabled`）。
    var id: String { get }
    func enable()
    func disable()
}

/// 管理所有功能模块的开关。后面加模块只需实现 `FeatureModule` 并放进 `modules`。
@MainActor
final class FeatureModules {
    static let shared = FeatureModules()

    private let store: SettingsStore
    let modules: [any FeatureModule]

    init(store: SettingsStore = SettingsStore(), modules: [any FeatureModule]? = nil) {
        self.store = store
        self.modules = modules ?? [ScreenshotModule.shared]
    }

    /// 应用启动时调用：已开启的模块启用，其余什么都不做。
    func applyAtLaunch() {
        for module in modules where store.isModuleEnabled(module.id) { module.enable() }
    }

    func isEnabled(_ id: String) -> Bool { store.isModuleEnabled(id) }

    /// 设置里切换开关：存下来并立刻启用或停用。
    func setEnabled(_ id: String, _ enabled: Bool) {
        store.setModule(id, enabled: enabled)
        guard let module = modules.first(where: { $0.id == id }) else { return }
        if enabled { module.enable() } else { module.disable() }
    }
}
