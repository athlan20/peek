import XCTest

@testable import Peek

final class NVMeTemperatureTests: XCTestCase {
    private typealias Fallback = NVMeTemperatureFallback

    func testAppleAndUnknownManufacturersSkipVirtualSMCAndSMART() {
        func unexpectedProbe() -> Bool {
            XCTFail("不应查询 VirtualSMC")
            return true
        }
        var fallback = Fallback()
        let manufacturers: [Any?] = [
            nil, "Apple Inc.", Data("Apple Inc.\0".utf8), "Other", "Acidanthera clone",
            Data([0xff]), Data("Acidanthera\0Other".utf8)
        ]
        for manufacturer in manufacturers {
            let value = fallback.temperature(
                existing: nil,
                supported: Fallback.supports(manufacturer: manufacturer, hasVirtualSMC: unexpectedProbe())
            ) {
                XCTFail("不应枚举或读取磁盘")
                return 318
            }
            XCTAssertNil(value)
        }
    }

    func testBothPlatformMarkersAreRequired() {
        for name in ["Acidanthera", "Acidanthera\0"] {
            XCTAssertTrue(Fallback.supports(manufacturer: name, hasVirtualSMC: true))
            XCTAssertTrue(Fallback.supports(manufacturer: Data(name.utf8), hasVirtualSMC: true))
            XCTAssertFalse(Fallback.supports(manufacturer: Data(name.utf8), hasVirtualSMC: false))
        }
    }

    func testNativeReadingSkipsPlatformDetectionAndAlwaysWinsOverCache() {
        var fallback = Fallback()
        func unexpectedProbe() -> Bool {
            XCTFail("已有温度时不应判断平台")
            return true
        }
        func existingReading() -> Double? {
            fallback.temperature(existing: 39.5, supported: unexpectedProbe()) {
                XCTFail("已有温度时不应读取 SMART")
                return 320
            }
        }
        XCTAssertEqual(existingReading(), 39.5)
        XCTAssertNotNil(fallback.temperature(existing: nil, supported: true) { 318 })
        XCTAssertEqual(existingReading(), 39.5)
    }

    func testOnlyOneExplicitlyInternalDriveIsEligible() {
        XCTAssertNil(Fallback.uniqueInternalDrive([]))
        XCTAssertNil(Fallback.uniqueInternalDrive([(1, nil), (2, "External")]))
        XCTAssertEqual(Fallback.uniqueInternalDrive([(1, "External"), (7, "Internal")]), 7)
        XCTAssertNil(Fallback.uniqueInternalDrive([(1, "Internal"), (2, "Internal")]))
    }

    func testConversionRateLimitAndRecoveryAfterReadFailure() throws {
        var fallback = Fallback()
        let start = ContinuousClock.now
        var reads = 0
        func sample(_ seconds: Int, _ kelvin: UInt16?) -> Double? {
            fallback.temperature(existing: nil, supported: true, now: start + .seconds(seconds)) {
                reads += 1
                return kelvin
            }
        }
        XCTAssertEqual(try XCTUnwrap(sample(0, 318)), 44.85, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(sample(29, 320)), 44.85, accuracy: 0.001)
        XCTAssertEqual(reads, 1)
        XCTAssertNil(sample(30, nil))
        XCTAssertNil(sample(59, 320))
        XCTAssertEqual(reads, 2)
        XCTAssertEqual(try XCTUnwrap(sample(60, 320)), 46.85, accuracy: 0.001)
        XCTAssertEqual(reads, 3)
    }

    func testRejectsInvalidAndOutOfRangeValues() {
        for kelvin: UInt16 in [0, 283, 394, .max] {
            var fallback = Fallback()
            XCTAssertNil(fallback.temperature(existing: nil, supported: true) { kelvin })
        }
    }
}
