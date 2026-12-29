import Foundation

/// 设置窗口里所有设置项的读写，和界面无关。
///
/// 全部存在 `UserDefaults`，key 已定，重启后保留：
/// - `clean.whitelist`：清理白名单（绝对路径），`CleanModel` 扫描时读它。
/// - `clean.projectRoots`：项目构建产物的扫描目录（绝对路径），留空用默认目录（R7）。
/// - `refreshIntervalSeconds`：面板打开时的采样间隔，`SystemMonitor` 读它。
/// - `app.language`：界面语言（`system` / `en` / `zh-Hans`），默认跟随系统。
/// - `app.appearance`：界面外观（`system` / `light` / `dark`），默认跟随系统。
/// - `app.menuBarMetric`：菜单栏显示指标（`cpu` / `memory` / `network` / `temperature` / `none`），默认 `cpu`。
/// - `app.menuBarShowIcon`：菜单栏是否显示 Bento 图标，默认 `true`。
/// - `app.menuBarNetworkIndicator`：菜单栏网速上下行标识（`arrows` / `dots` / `none`），默认 `arrows`。
///
/// - `modules.<id>.enabled`：功能模块开关，缺省关闭（旧数据没有这个键，所以全部关闭）。
/// - `screenshot.hotkey.keyCode` / `screenshot.hotkey.modifiers`：截图快捷键，缺省 ⌘⇧2。
/// - `screenshot.saveDirectory`：截图保存目录（绝对路径），缺省桌面。
/// - `screenshot.mosaicMode`：截图马赛克模式（`pixelate` / `blur`），缺省 `pixelate`。
/// - `switcher.trigger`：应用切换呼出键（`optionTab` / `commandTab`），缺省 ⌘-Tab（接管系统切换器）。
/// - `findCursor.style`：找鼠标光圈效果（`aurora` / `spotlight` / `radar` / `crosshair` / `focus`），缺省 `aurora`。
/// - `findCursor.duration`：找鼠标动画总时长（秒，0.8 / 1 / 1.5 / 2 / 3 / 5），缺省 1.5。
/// - `findCursor.doubleTap`：双击哪个修饰键触发（`command` / `option` / `control` / `shift` / `off`），缺省 `command`。
/// - `switcher.expandDelayMs`：应用切换自动展开窗口列表的延迟（毫秒，200–1000），缺省 400。
///
/// `UserDefaults` 可注入，测试里用临时 suite。
struct SettingsStore {
    static let whitelistKey = "clean.whitelist"
    static let projectRootsKey = "clean.projectRoots"
    static let refreshIntervalKey = "refreshIntervalSeconds"
    static let appLanguageKey = "app.language"
    static let appAppearanceKey = "app.appearance"
    static let menuBarMetricKey = "app.menuBarMetric"
    static let menuBarShowIconKey = "app.menuBarShowIcon"
    static let menuBarNetworkIndicatorKey = "app.menuBarNetworkIndicator"
    static let screenshotHotKeyCodeKey = "screenshot.hotkey.keyCode"
    static let screenshotHotKeyModifiersKey = "screenshot.hotkey.modifiers"
    static let screenshotSaveDirectoryKey = "screenshot.saveDirectory"
    static let screenshotMosaicModeKey = "screenshot.mosaicMode"
    static let switcherTriggerKey = "switcher.trigger"
    static let findCursorStyleKey = "findCursor.style"
    static let findCursorDoubleTapKey = "findCursor.doubleTap"
    static let findCursorDurationKey = "findCursor.duration"
    static let switcherExpandDelayKey = "switcher.expandDelayMs"

    /// 面板打开时可选的采样间隔（秒）。
    static let refreshIntervalOptions = [1, 3, 5, 10]
    static let defaultRefreshInterval = 3

    var defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    // MARK: - 路径列表（白名单、扫描目录共用）

    /// 规范化并去重，保留第一次出现的顺序。规范化失败（相对路径、含 `..` 等）的项丢掉。
    static func normalizedPaths(_ paths: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for path in paths {
            guard let normalized = CleanGuard.normalized(path), !seen.contains(normalized) else { continue }
            seen.insert(normalized)
            result.append(normalized)
        }
        return result
    }

    func paths(forKey key: String) -> [String] {
        Self.normalizedPaths(defaults.stringArray(forKey: key) ?? [])
    }

    func setPaths(_ paths: [String], forKey key: String) {
        defaults.set(Self.normalizedPaths(paths), forKey: key)
    }

    // MARK: - 白名单

    var whitelist: [String] {
        paths(forKey: Self.whitelistKey)
    }

    /// 追加。规范化失败或已存在的不重复加。
    func addToWhitelist(_ paths: [String]) {
        setPaths(whitelist + paths, forKey: Self.whitelistKey)
    }

    func removeFromWhitelist(_ path: String) {
        setPaths(whitelist.filter { $0 != path }, forKey: Self.whitelistKey)
    }

    // MARK: - 项目扫描目录

    var projectRoots: [String] {
        paths(forKey: Self.projectRootsKey)
    }

    /// 追加。规范化失败或已存在的不重复加。
    func addProjectRoots(_ paths: [String]) {
        setPaths(projectRoots + paths, forKey: Self.projectRootsKey)
    }

    func removeProjectRoot(_ path: String) {
        setPaths(projectRoots.filter { $0 != path }, forKey: Self.projectRootsKey)
    }

    // MARK: - 刷新间隔

    /// 没有、不是整数或不在选项里时用默认 3 秒。
    static func refreshInterval(from defaults: UserDefaults) -> Int {
        let value = defaults.integer(forKey: refreshIntervalKey)
        return refreshIntervalOptions.contains(value) ? value : defaultRefreshInterval
    }

    /// 读到无效值时回退到默认，写入时也收敛到选项里。
    var refreshInterval: Int {
        get { Self.refreshInterval(from: defaults) }
        nonmutating set {
            let value = Self.refreshIntervalOptions.contains(newValue) ? newValue : Self.defaultRefreshInterval
            defaults.set(value, forKey: Self.refreshIntervalKey)
        }
    }

    // MARK: - 界面语言

    /// 没有或不是有效语言值时回退到跟随系统。
    nonisolated static func appLanguage(from defaults: UserDefaults) -> AppLanguage {
        guard let raw = defaults.string(forKey: appLanguageKey),
              let language = AppLanguage(rawValue: raw)
        else { return .system }
        return language
    }

    var appLanguage: AppLanguage {
        get { Self.appLanguage(from: defaults) }
        nonmutating set {
            defaults.set(newValue.rawValue, forKey: Self.appLanguageKey)
        }
    }

    // MARK: - 界面外观

    /// 没有或不是有效外观值时回退到跟随系统。
    nonisolated static func appAppearance(from defaults: UserDefaults) -> AppAppearance {
        guard let raw = defaults.string(forKey: appAppearanceKey),
              let appearance = AppAppearance(rawValue: raw)
        else { return .system }
        return appearance
    }

    var appAppearance: AppAppearance {
        get { Self.appAppearance(from: defaults) }
        nonmutating set {
            defaults.set(newValue.rawValue, forKey: Self.appAppearanceKey)
        }
    }

    // MARK: - 菜单栏显示指标

    /// 没有或不是有效指标值时回退到 CPU。
    nonisolated static func menuBarMetric(from defaults: UserDefaults) -> MenuBarMetric {
        guard let raw = defaults.string(forKey: menuBarMetricKey),
              let metric = MenuBarMetric(rawValue: raw)
        else { return .cpu }
        return metric
    }

    var menuBarMetric: MenuBarMetric {
        get { Self.menuBarMetric(from: defaults) }
        nonmutating set {
            defaults.set(newValue.rawValue, forKey: Self.menuBarMetricKey)
        }
    }

    // MARK: - 菜单栏显示图标

    /// 没有或不是布尔值（兼容旧数据）时默认显示图标。
    nonisolated static func menuBarShowIcon(from defaults: UserDefaults) -> Bool {
        guard let raw = defaults.object(forKey: menuBarShowIconKey),
              let flag = raw as? Bool
        else { return true }
        return flag
    }

    var menuBarShowIcon: Bool {
        get { Self.menuBarShowIcon(from: defaults) }
        nonmutating set {
            defaults.set(newValue, forKey: Self.menuBarShowIconKey)
        }
    }

    // MARK: - 菜单栏网速上下行标识

    /// 没有或不是有效值（兼容旧数据）时回退到箭头。
    nonisolated static func menuBarNetworkIndicator(from defaults: UserDefaults) -> MenuBarNetworkIndicator {
        guard let raw = defaults.string(forKey: menuBarNetworkIndicatorKey),
              let indicator = MenuBarNetworkIndicator(rawValue: raw)
        else { return .arrows }
        return indicator
    }

    var menuBarNetworkIndicator: MenuBarNetworkIndicator {
        get { Self.menuBarNetworkIndicator(from: defaults) }
        nonmutating set {
            defaults.set(newValue.rawValue, forKey: Self.menuBarNetworkIndicatorKey)
        }
    }

    // MARK: - 功能模块

    static func moduleKey(_ id: String) -> String { "modules.\(id).enabled" }

    /// 没有这个键（旧数据）一律视为关闭。
    func isModuleEnabled(_ id: String) -> Bool {
        defaults.bool(forKey: Self.moduleKey(id))
    }

    func setModule(_ id: String, enabled: Bool) {
        defaults.set(enabled, forKey: Self.moduleKey(id))
    }

    // MARK: - 应用切换

    /// 没有或不是有效值时回退到 ⌘-Tab。
    var switcherTrigger: SwitcherTrigger {
        get {
            guard let raw = defaults.string(forKey: Self.switcherTriggerKey),
                  let trigger = SwitcherTrigger(rawValue: raw)
            else { return .commandTab }
            return trigger
        }
        nonmutating set {
            defaults.set(newValue.rawValue, forKey: Self.switcherTriggerKey)
        }
    }

    /// 自动展开延迟（毫秒）。没有键（旧数据）用 400，范围外夹到 200–1000。
    var switcherExpandDelay: Int {
        get {
            guard defaults.object(forKey: Self.switcherExpandDelayKey) != nil else {
                return ExpandDelay.defaultMilliseconds
            }
            return ExpandDelay.clamped(defaults.integer(forKey: Self.switcherExpandDelayKey))
        }
        nonmutating set {
            defaults.set(ExpandDelay.clamped(newValue), forKey: Self.switcherExpandDelayKey)
        }
    }

    // MARK: - 找鼠标

    /// 没有或不是有效值时回退到极光环。
    var findCursorStyle: FindCursorStyle {
        get { defaults.string(forKey: Self.findCursorStyleKey).flatMap(FindCursorStyle.init) ?? .default }
        nonmutating set { defaults.set(newValue.rawValue, forKey: Self.findCursorStyleKey) }
    }

    /// 没有时回退到 1.5 秒；不在可选项里的值取最接近的一项。
    var findCursorDuration: Double {
        get {
            guard defaults.object(forKey: Self.findCursorDurationKey) != nil else { return FindCursorDuration.default }
            return FindCursorDuration.nearest(defaults.double(forKey: Self.findCursorDurationKey))
        }
        nonmutating set { defaults.set(FindCursorDuration.nearest(newValue), forKey: Self.findCursorDurationKey) }
    }

    /// 没有或不是有效值时回退到 ⌘。
    var findCursorDoubleTap: DoubleTapKey {
        get { defaults.string(forKey: Self.findCursorDoubleTapKey).flatMap(DoubleTapKey.init) ?? .command }
        nonmutating set { defaults.set(newValue.rawValue, forKey: Self.findCursorDoubleTapKey) }
    }

    // MARK: - 截图

    /// 没有或无效（不含 ⌘⌃⌥ 之一）时回退默认 ⌘⇧2。
    var screenshotHotKey: KeyCombo {
        get {
            guard defaults.object(forKey: Self.screenshotHotKeyCodeKey) != nil,
                  defaults.object(forKey: Self.screenshotHotKeyModifiersKey) != nil
            else { return .screenshotDefault }
            let combo = KeyCombo(
                keyCode: UInt32(max(0, defaults.integer(forKey: Self.screenshotHotKeyCodeKey))),
                modifiers: UInt32(max(0, defaults.integer(forKey: Self.screenshotHotKeyModifiersKey))))
            return combo.isValid ? combo : .screenshotDefault
        }
        nonmutating set {
            guard newValue.isValid else { return }
            defaults.set(Int(newValue.keyCode), forKey: Self.screenshotHotKeyCodeKey)
            defaults.set(Int(newValue.modifiers), forKey: Self.screenshotHotKeyModifiersKey)
        }
    }

    /// 上次保存截图的文件夹（设置里不再显示，只用来让存储对话框默认打开这里）；没有返回 nil。
    var screenshotSaveDirectoryPath: String? {
        get {
            guard let raw = defaults.string(forKey: Self.screenshotSaveDirectoryKey),
                  let path = CleanGuard.normalized(raw)
            else { return nil }
            return path
        }
        nonmutating set {
            if let newValue, let path = CleanGuard.normalized(newValue) {
                defaults.set(path, forKey: Self.screenshotSaveDirectoryKey)
            } else {
                defaults.removeObject(forKey: Self.screenshotSaveDirectoryKey)
            }
        }
    }

    /// 截图马赛克模式（像素块 / 高斯模糊）；没有或无效时回退像素块。
    var screenshotMosaicMode: MosaicMode {
        get { defaults.string(forKey: Self.screenshotMosaicModeKey).flatMap(MosaicMode.init) ?? .pixelate }
        nonmutating set { defaults.set(newValue.rawValue, forKey: Self.screenshotMosaicModeKey) }
    }

    /// 存储对话框默认打开的文件夹：上次保存的（还存在才用），否则桌面。
    func screenshotSaveDirectory(fileManager: FileManager = .default) -> URL {
        if let path = screenshotSaveDirectoryPath {
            var isDir: ObjCBool = false
            if fileManager.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue {
                return URL(fileURLWithPath: path, isDirectory: true)
            }
        }
        return fileManager.urls(for: .desktopDirectory, in: .userDomainMask).first
            ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Desktop", isDirectory: true)
    }
}
