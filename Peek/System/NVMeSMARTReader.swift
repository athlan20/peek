#if arch(x86_64) || DEBUG
import Foundation
import IOKit

/// 仅在完整采样缺少 SSD 读数时使用。纯判断和限频逻辑也在 ARM Debug 下测试。
struct NVMeTemperatureFallback {
    private var nextAttempt: ContinuousClock.Instant?
    private var cached: Double?

    static func supports(manufacturer: Any?, hasVirtualSMC: @autoclosure () -> Bool) -> Bool {
        // IORegistry 的固件字符串可能是带结尾 NUL 的 CFData，也可能是 CFString。
        let name: String?
        if let bytes = manufacturer as? Data {
            name = String(data: bytes, encoding: .utf8)
        } else {
            name = manufacturer as? String
        }
        return (name == "Acidanthera" || name == "Acidanthera\0") && hasVirtualSMC()
    }

    // 不依赖 disk0 或枚举顺序，多块内置 NVMe 时不猜测读数归属。
    static func uniqueInternalDrive(
        _ devices: [(service: io_service_t, location: String?)]
    ) -> io_service_t? {
        let internalDrives = devices.filter { $0.location == "Internal" }
        return internalDrives.count == 1 ? internalDrives.first?.service : nil
    }

    mutating func temperature(
        existing: Double?, supported: @autoclosure () -> Bool,
        now: @autoclosure () -> ContinuousClock.Instant = .now,
        readKelvin: () -> UInt16?
    ) -> Double? {
        if let existing { return existing }
        guard supported() else { return nil }
        let instant = now()
        if let nextAttempt, instant < nextAttempt { return cached }
        nextAttempt = instant + .seconds(30)
        cached = readKelvin().flatMap { kelvin in
            let celsius = Double(kelvin) - 273.15
            return (10...120).contains(celsius) ? celsius : nil
        }
        return cached
    }
}
#endif

#if arch(x86_64)
enum NVMeSMARTReader {
    // 首次缺值才探测一次。仅有 OpenCore 或 Intel 机型标识不足以启用。
    static let isSupported: Bool = {
        let platform = IOServiceGetMatchingService(
            kIOMainPortDefault, IOServiceMatching("IOPlatformExpertDevice"))
        guard platform != 0 else { return false }
        defer { IOObjectRelease(platform) }
        return NVMeTemperatureFallback.supports(
            manufacturer: property(platform, "manufacturer"), hasVirtualSMC: hasVirtualSMC())
    }()

    private static func hasVirtualSMC() -> Bool {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("VirtualSMC"))
        guard service != 0 else { return false }
        IOObjectRelease(service)
        return true
    }

    private static func property(_ service: io_service_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue()
    }

    static func readKelvin() -> UInt16? {
        guard isSupported else { return nil }
        let match = ["IOPropertyMatch": [kIOPropertyNVMeSMARTCapableKey: true]]
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, match as CFDictionary, &iterator)
            == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }

        var devices: [(service: io_service_t, location: String?)] = []
        defer { for device in devices { IOObjectRelease(device.service) } }
        while case let service = IOIteratorNext(iterator), service != 0 {
            let info = property(service, "Protocol Characteristics") as? [String: Any]
            devices.append((service, info?["Physical Interconnect Location"] as? String))
        }
        guard IOIteratorIsValid(iterator) != 0,
            let selected = NVMeTemperatureFallback.uniqueInternalDrive(devices)
        else { return nil }
        return readTemperature(from: selected)
    }

    private static func readTemperature(from service: io_service_t) -> UInt16? {
        var plugin: UnsafeMutablePointer<UnsafeMutablePointer<IOCFPlugInInterface>?>?
        var score: Int32 = 0
        guard IOCreatePlugInInterfaceForService(
            service, PeekSMARTClientID(), PeekPlugInID(), &plugin, &score
        ) == KERN_SUCCESS, let plugin else { return nil }
        // 在 SMART 接口释放后再销毁插件，提前销毁会使 SMARTReadData 失败。
        defer { IODestroyPlugInInterface(plugin) }

        var raw: UnsafeMutableRawPointer?
        guard let query = plugin.pointee?.pointee.QueryInterface,
            query(plugin, PeekSMARTInterfaceID(), &raw) == 0, let raw else { return nil }
        let smart = raw.assumingMemoryBound(to: UnsafeMutablePointer<IONVMeSMARTInterface>?.self)
        guard let table = smart.pointee, let release = table.pointee.Release else { return nil }
        defer { _ = release(raw) }

        var data = NVMeSMARTData()
        guard let read = table.pointee.SMARTReadData,
            read(raw, &data) == kIOReturnSuccess else { return nil }
        return UInt16(littleEndian: data.TEMPERATURE)
    }
}
#endif
