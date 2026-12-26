import AppKit
import XCTest
@testable import Peek

/// `SettingsStore` 的读写测试。全部用临时 suite，不碰真实用户设置。
final class SettingsStoreTests: XCTestCase {
    private var suiteName = ""
    private var defaults: UserDefaults!
    private var store: SettingsStore!

    override func setUpWithError() throws {
        suiteName = "cc.yuntianyou.peek.tests.settings-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        store = SettingsStore(defaults: defaults)
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        store = nil
    }

    // MARK: - 白名单

    func testAddWhitelistNormalizesAndDedupes() {
        store.addToWhitelist(["/a//b/", "/a/b", "relative/path", "/a/../b", "/c/d"])
        XCTAssertEqual(store.whitelist, ["/a/b", "/c/d"])
    }

    func testAddWhitelistKeepsExistingEntries() {
        store.addToWhitelist(["/one"])
        store.addToWhitelist(["/one", "/two"])
        XCTAssertEqual(store.whitelist, ["/one", "/two"])
    }

    func testRemoveFromWhitelist() {
        store.addToWhitelist(["/one", "/two", "/three"])
        store.removeFromWhitelist("/two")
        XCTAssertEqual(store.whitelist, ["/one", "/three"])
    }

    func testWhitelistReadNormalizesStoredValues() {
        defaults.set(["/x//y/", "/x/y", "/z/../w"], forKey: SettingsStore.whitelistKey)
        XCTAssertEqual(store.whitelist, ["/x/y"])
    }

    // MARK: - 项目扫描目录

    func testProjectRootsNormalizeAndDedupe() {
        store.addProjectRoots(["/work//a/", "/work/a", "no-slash", "/work/b"])
        XCTAssertEqual(store.projectRoots, ["/work/a", "/work/b"])
        store.removeProjectRoot("/work/a")
        XCTAssertEqual(store.projectRoots, ["/work/b"])
    }

    func testProjectRootsEmptyByDefault() {
        XCTAssertTrue(store.projectRoots.isEmpty)
    }

    // MARK: - 刷新间隔

    func testRefreshIntervalDefaultsToThreeSeconds() {
        XCTAssertEqual(SettingsStore.refreshIntervalOptions, [1, 3, 5, 10])
        XCTAssertEqual(store.refreshInterval, 3)
        XCTAssertEqual(SettingsStore.refreshInterval(from: defaults), 3)
    }

    func testRefreshIntervalKeepsValidValues() {
        for seconds in SettingsStore.refreshIntervalOptions {
            store.refreshInterval = seconds
            XCTAssertEqual(defaults.integer(forKey: SettingsStore.refreshIntervalKey), seconds)
            XCTAssertEqual(store.refreshInterval, seconds)
        }
    }

    func testRefreshIntervalFallsBackForInvalidStoredValues() {
        for value in [0, 2, 7, -1, 100] {
            defaults.set(value, forKey: SettingsStore.refreshIntervalKey)
            XCTAssertEqual(store.refreshInterval, 3, "stored \(value) should fall back to 3")
        }
        defaults.set("abc", forKey: SettingsStore.refreshIntervalKey)
        XCTAssertEqual(store.refreshInterval, 3)
    }

    func testRefreshIntervalWriteClampsInvalidValues() {
        store.refreshInterval = 7
        XCTAssertEqual(store.refreshInterval, 3)
        XCTAssertEqual(defaults.integer(forKey: SettingsStore.refreshIntervalKey), 3)
    }

    // MARK: - 界面语言

    func testAppLanguageDefaultsToSystem() {
        XCTAssertEqual(store.appLanguage, .system)
        XCTAssertEqual(SettingsStore.appLanguage(from: defaults), .system)
    }

    func testAppLanguagePersistsValidValues() {
        for language in AppLanguage.allCases {
            store.appLanguage = language
            XCTAssertEqual(defaults.string(forKey: SettingsStore.appLanguageKey), language.rawValue)
            XCTAssertEqual(store.appLanguage, language)
        }
    }

    func testAppLanguageFallsBackToSystemForInvalidStoredValue() {
        defaults.set("fr-FR", forKey: SettingsStore.appLanguageKey)
        XCTAssertEqual(store.appLanguage, .system)
    }

    // MARK: - 界面外观

    func testAppAppearanceDefaultsToSystem() {
        XCTAssertEqual(store.appAppearance, .system)
        XCTAssertEqual(SettingsStore.appAppearance(from: defaults), .system)
        XCTAssertNil(AppAppearance.system.colorScheme)
        XCTAssertEqual(AppAppearance.light.colorScheme, .light)
        XCTAssertEqual(AppAppearance.dark.colorScheme, .dark)
    }

    func testAppAppearancePersistsValidValues() {
        for appearance in AppAppearance.allCases {
            store.appAppearance = appearance
            XCTAssertEqual(defaults.string(forKey: SettingsStore.appAppearanceKey), appearance.rawValue)
            XCTAssertEqual(store.appAppearance, appearance)
        }
    }

    func testAppAppearanceFallsBackToSystemForInvalidStoredValue() {
        defaults.set("sepia", forKey: SettingsStore.appAppearanceKey)
        XCTAssertEqual(store.appAppearance, .system)
    }

    // MARK: - 菜单栏显示指标

    func testMenuBarMetricDefaultsToCPU() {
        XCTAssertEqual(store.menuBarMetric, .cpu)
        XCTAssertEqual(SettingsStore.menuBarMetric(from: defaults), .cpu)
    }

    func testMenuBarMetricPersistsValidValues() {
        for metric in MenuBarMetric.allCases {
            store.menuBarMetric = metric
            XCTAssertEqual(defaults.string(forKey: SettingsStore.menuBarMetricKey), metric.rawValue)
            XCTAssertEqual(store.menuBarMetric, metric)
        }
    }

    func testMenuBarMetricFallsBackToCPUForInvalidStoredValue() {
        defaults.set("health", forKey: SettingsStore.menuBarMetricKey)
        XCTAssertEqual(store.menuBarMetric, .cpu)
    }

    func testMenuBarMetricFormatting() {
        let snap = SystemSnapshot.sample
        XCTAssertEqual(MenuBarMetric.cpu.formattedText(for: snap), PanelFormat.percent(snap.cpu.total))
        XCTAssertEqual(MenuBarMetric.memory.formattedText(for: snap), PanelFormat.percent(snap.memory.usedFraction))
        XCTAssertEqual(
            MenuBarMetric.temperature.formattedText(for: snap),
            PanelFormat.temperature(snap.thermal.temperatureCelsius))
        XCTAssertNil(MenuBarMetric.none.formattedText(for: snap))

        XCTAssertEqual(MenuBarMetric.compactRate(0), "0K")
        XCTAssertEqual(MenuBarMetric.compactRate(240_000), "240K")
        XCTAssertEqual(MenuBarMetric.compactRate(999_600), "1M")
        XCTAssertEqual(MenuBarMetric.compactRate(1_250_000), "1.3M")
        XCTAssertEqual(MenuBarMetric.compactRate(12_400_000), "12M")
        XCTAssertEqual(MenuBarMetric.compactRate(2_000_000_000), "2G")
        XCTAssertEqual(MenuBarMetric.compactRate(12_600_000_000), "13G")
    }

    func testMenuBarDisplayValueMatchesFormattedText() {
        let snap = SystemSnapshot.sample
        for metric in MenuBarMetric.allCases {
            let value = MenuBarDisplayValue.make(metric: metric, snapshot: snap)
            XCTAssertEqual(value.accessibilityValue, metric.formattedText(for: snap))
        }
        XCTAssertEqual(MenuBarDisplayValue.make(metric: .none, snapshot: snap), .none)
    }

    func testSamplingEngineMenuBarCollectSmoke() async {
        let engine = SamplingEngine()
        for metric in MenuBarMetric.allCases {
            _ = await engine.primeForMenuBar(metric)
            let value = await engine.collectMenuBarValue(for: metric)
            if metric == .none {
                XCTAssertEqual(value, .none)
            } else {
                XCTAssertNotNil(value.accessibilityValue)
            }
        }
    }

    // MARK: - 菜单栏隐藏图标与无箭头网络渲染

    func testMenuBarShowIconDefaultsToTrueAndPersists() {
        // 旧数据没有该键时默认显示图标
        XCTAssertTrue(store.menuBarShowIcon)
        XCTAssertTrue(SettingsStore.menuBarShowIcon(from: defaults))

        store.menuBarShowIcon = false
        XCTAssertEqual(defaults.object(forKey: SettingsStore.menuBarShowIconKey) as? Bool, false)
        XCTAssertFalse(store.menuBarShowIcon)
        XCTAssertFalse(SettingsStore.menuBarShowIcon(from: defaults))

        store.menuBarShowIcon = true
        XCTAssertEqual(defaults.object(forKey: SettingsStore.menuBarShowIconKey) as? Bool, true)
        XCTAssertTrue(store.menuBarShowIcon)
    }

    func testMenuBarShowIconFallsBackToTrueForInvalidStoredValue() {
        defaults.set("no", forKey: SettingsStore.menuBarShowIconKey)
        XCTAssertTrue(store.menuBarShowIcon)
        XCTAssertTrue(SettingsStore.menuBarShowIcon(from: defaults))
    }

    @MainActor
    func testMenuBarMetricManagerPersistsShowIcon() {
        let manager = MenuBarMetricManager(store: store)
        XCTAssertTrue(manager.showIcon)

        manager.setShowIcon(false)
        XCTAssertFalse(manager.showIcon)
        XCTAssertFalse(store.menuBarShowIcon)

        let reloaded = MenuBarMetricManager(store: store)
        XCTAssertFalse(reloaded.showIcon)

        manager.setShowIcon(true)
        XCTAssertTrue(manager.showIcon)
        XCTAssertTrue(store.menuBarShowIcon)
    }

    func testMenuBarEffectiveShowIconFallback() {
        XCTAssertTrue(MenuBarStatusImage.effectiveShowIcon(for: .none, showIcon: false))
        XCTAssertTrue(MenuBarStatusImage.effectiveShowIcon(for: .none, showIcon: true))
        XCTAssertFalse(MenuBarStatusImage.effectiveShowIcon(for: .singleLine(metric: .cpu, text: "23%"), showIcon: false))
        XCTAssertTrue(MenuBarStatusImage.effectiveShowIcon(for: .singleLine(metric: .cpu, text: "23%"), showIcon: true))
        XCTAssertFalse(MenuBarStatusImage.effectiveShowIcon(for: .network(up: "240K", down: "1.2M"), showIcon: false))
    }

    @MainActor
    func testMenuBarStatusImageSizesAndNoneFallback() throws {
        let noneWithIcon = MenuBarStatusImage.render(value: .none, showIcon: true)
        let noneWithoutIcon = MenuBarStatusImage.render(value: .none, showIcon: false)
        XCTAssertTrue(noneWithIcon === noneWithoutIcon)
        XCTAssertTrue(noneWithoutIcon.isTemplate)
        XCTAssertEqual(noneWithoutIcon.size, NSSize(width: MenuBarStatusImage.iconSize, height: MenuBarStatusImage.iconSize))
        XCTAssertTrue(try hasOpaquePixel(in: noneWithoutIcon, rect: NSRect(x: 0, y: 0, width: 15, height: 15)))

        let iconOffset = MenuBarStatusImage.iconSize + MenuBarStatusImage.iconGap
        let cases: [(MenuBarDisplayValue, CGFloat)] = [
            (.singleLine(metric: .cpu, text: "23%"), MenuBarStatusImage.percentWidth),
            (.singleLine(metric: .memory, text: "68%"), MenuBarStatusImage.percentWidth),
            (.singleLine(metric: .temperature, text: "43°C"), MenuBarStatusImage.tempWidth),
            (.network(up: "240K", down: "1.2M"), MenuBarStatusImage.rateValueWidth),
        ]

        for (value, expectedTextWidth) in cases {
            let withIcon = MenuBarStatusImage.render(value: value, showIcon: true)
            let withoutIcon = MenuBarStatusImage.render(value: value, showIcon: false)
            XCTAssertTrue(withIcon.isTemplate)
            XCTAssertTrue(withoutIcon.isTemplate)
            XCTAssertEqual(withIcon.size, NSSize(width: iconOffset + expectedTextWidth, height: MenuBarStatusImage.height))
            XCTAssertEqual(withoutIcon.size, NSSize(width: expectedTextWidth, height: MenuBarStatusImage.height))
            XCTAssertEqual(withIcon.size.width - withoutIcon.size.width, iconOffset)
        }
    }

    @MainActor
    func testMenuBarStatusImageFixedWidthZeroJitter() {
        let cpuValues = ["5%", "23%", "99%", "100%"].map { MenuBarDisplayValue.singleLine(metric: .cpu, text: $0) }
        let tempValues = ["4°C", "43°C", "99°C", "100°C"].map { MenuBarDisplayValue.singleLine(metric: .temperature, text: $0) }
        let netValues = [
            MenuBarDisplayValue.network(up: "0K", down: "0K"),
            MenuBarDisplayValue.network(up: "240K", down: "1.2M"),
            MenuBarDisplayValue.network(up: "999K", down: "999K"),
        ]

        for group in [cpuValues, tempValues, netValues] {
            for showIcon in [true, false] {
                let widths = Set(group.map { MenuBarStatusImage.render(value: $0, showIcon: showIcon).size.width })
                XCTAssertEqual(widths.count, 1, "Expected constant width for showIcon=\(showIcon), got \(widths)")
            }
        }
    }

    @MainActor
    func testMenuBarStatusImageCacheKeyIncludesShowIcon() {
        let value = MenuBarDisplayValue.singleLine(metric: .cpu, text: "42%")
        let withIconFirst = MenuBarStatusImage.render(value: value, showIcon: true)
        let withoutIconFirst = MenuBarStatusImage.render(value: value, showIcon: false)
        let withIconSecond = MenuBarStatusImage.render(value: value, showIcon: true)
        let withoutIconSecond = MenuBarStatusImage.render(value: value, showIcon: false)

        XCTAssertTrue(withIconFirst !== withoutIconFirst)
        XCTAssertTrue(withIconFirst === withIconSecond)
        XCTAssertTrue(withoutIconFirst === withoutIconSecond)
        XCTAssertGreaterThan(withIconFirst.size.width, withoutIconFirst.size.width)
    }

    @MainActor
    func testMenuBarNetworkHasNoArrowsAndKeepsAccessibilitySemantics() throws {
        let value = MenuBarDisplayValue.network(up: "0K", down: "0K")
        XCTAssertEqual(value.accessibilityValue, "↑0K ↓0K")

        let arrowWidth = ceil(("↑" as NSString).size(withAttributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .medium),
        ]).width)
        let image = MenuBarStatusImage.render(value: value, showIcon: false)
        XCTAssertEqual(image.size.width, MenuBarStatusImage.rateValueWidth)
        XCTAssertLessThan(image.size.width, arrowWidth + 1 + MenuBarStatusImage.rateValueWidth)

        // 右对齐绘制 "0K" 时，左侧原本画 ↑ / ↓ 箭头的区域应完全透明（无像素）
        XCTAssertFalse(try hasOpaquePixel(in: image, rect: NSRect(x: 0, y: 0, width: arrowWidth, height: MenuBarStatusImage.height)))
        // 上下两行数字均应有绘制像素
        let halfH = MenuBarStatusImage.height / 2
        XCTAssertTrue(try hasOpaquePixel(in: image, rect: NSRect(x: arrowWidth, y: 0, width: image.size.width - arrowWidth, height: halfH)))
        XCTAssertTrue(try hasOpaquePixel(in: image, rect: NSRect(x: arrowWidth, y: halfH, width: image.size.width - arrowWidth, height: halfH)))
    }

    private func hasOpaquePixel(in image: NSImage, rect: NSRect) throws -> Bool {
        let width = Int(ceil(image.size.width))
        let height = Int(ceil(image.size.height))
        let rep = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: width,
            pixelsHigh: height,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: width * 4,
            bitsPerPixel: 32
        ))
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: rep))
        image.draw(in: NSRect(origin: .zero, size: image.size))
        NSGraphicsContext.current?.flushGraphics()

        let minX = max(0, Int(floor(rect.minX)))
        let maxX = min(width, Int(ceil(rect.maxX)))
        let minY = max(0, Int(floor(rect.minY)))
        let maxY = min(height, Int(ceil(rect.maxY)))
        for y in minY..<maxY {
            for x in minX..<maxX {
                if let color = rep.colorAt(x: x, y: y), color.alphaComponent > 0.05 {
                    return true
                }
            }
        }
        return false
    }
}