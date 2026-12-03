import XCTest
@testable import Peek

/// 磁盘分析里直接删除后：条目立刻从视图去掉，当前层和上层的大小同步扣减。
/// 只在临时目录里造数据。
final class AnalyzeDeleteTests: XCTestCase {
    private var root: URL!
    private var cacheFile: URL!

    override func setUpWithError() throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("peek-analyze-delete-\(UUID().uuidString)", isDirectory: true)
        root = base.appendingPathComponent("root", isDirectory: true)
        cacheFile = base.appendingPathComponent("cache.json")
        let sub = root.appendingPathComponent("sub", isDirectory: true)
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        try Data(count: 400_000).write(to: sub.appendingPathComponent("a.bin"))
        try Data(count: 200_000).write(to: sub.appendingPathComponent("b.bin"))
        try Data(count: 100_000).write(to: root.appendingPathComponent("c.bin"))
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root.deletingLastPathComponent())
    }

    @MainActor
    private func waitForScan(_ model: AnalyzeModel) async {
        for _ in 0..<200 {
            if !model.isScanning, !model.stack.isEmpty { return }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTFail("scan did not finish")
    }

    @MainActor
    func testDirectDeleteRemovesTileAndShrinksAncestors() async {
        let model = AnalyzeModel(cacheURL: cacheFile, probeFullDiskAccess: { true })
        model.open(root)
        defer { model.stop() }
        await waitForScan(model)
        guard let sub = model.items.first(where: { $0.name == "sub" }) else { return XCTFail("no sub") }
        let rootTotal = model.totalBytes
        model.enter(sub)
        await waitForScan(model)
        guard let a = model.items.first(where: { $0.name == "a.bin" }) else { return XCTFail("no a.bin") }
        let subTotal = model.totalBytes

        model.requestDelete(a)
        XCTAssertEqual(model.pendingDelete?.url, a.url)
        await model.performDelete(a)

        XCTAssertNil(model.errorMessage)
        XCTAssertFalse(FileManager.default.fileExists(atPath: a.url.path))
        XCTAssertNil(model.items.first { $0.name == "a.bin" })
        XCTAssertEqual(model.totalBytes, subTotal - a.size)
        model.goBack()
        XCTAssertEqual(model.totalBytes, rootTotal - a.size)
        let shrunk = model.items.first { $0.name == "sub" }
        XCTAssertEqual(shrunk?.size, sub.size - a.size)
        XCTAssertNotNil(model.items.first { $0.name == "c.bin" })
    }

    @MainActor
    func testCancelledDeleteRequestKeepsFile() async {
        let model = AnalyzeModel(cacheURL: cacheFile, probeFullDiskAccess: { true })
        model.open(root)
        defer { model.stop() }
        await waitForScan(model)
        guard let c = model.items.first(where: { $0.name == "c.bin" }) else { return XCTFail("no c.bin") }
        model.requestDelete(c)
        model.pendingDelete = nil
        model.confirmDelete()
        XCTAssertTrue(FileManager.default.fileExists(atPath: c.url.path))
        XCTAssertNotNil(model.items.first { $0.name == "c.bin" })
    }

    @MainActor
    func testFailedDeleteKeepsItemAndReportsError() async {
        let model = AnalyzeModel(cacheURL: cacheFile, probeFullDiskAccess: { true })
        model.open(root)
        defer { model.stop() }
        await waitForScan(model)
        guard let c = model.items.first(where: { $0.name == "c.bin" }) else { return XCTFail("no c.bin") }
        // 文件已被别处删掉：removeItem 失败，条目留在视图里并提示。
        try? FileManager.default.removeItem(at: c.url)
        await model.performDelete(c)
        XCTAssertNotNil(model.errorMessage)
        XCTAssertNotNil(model.items.first { $0.name == "c.bin" })
    }

    func testProtectedPathsAreNotDeletable() {
        XCTAssertFalse(AnalyzeModel.isDeletable(AnalyzeModel.homeURL))
        XCTAssertFalse(AnalyzeModel.isDeletable(URL(fileURLWithPath: "/Applications")))
        XCTAssertFalse(AnalyzeModel.isDeletable(URL(fileURLWithPath: "/")))
        XCTAssertTrue(AnalyzeModel.isDeletable(AnalyzeModel.homeURL.appendingPathComponent("Library/Caches/foo")))
    }
}
