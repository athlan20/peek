import AppKit
import CoreGraphics
@preconcurrency import ScreenCaptureKit

/// 屏幕录制权限和抓取。只在用户触发截图时才调用，模块关闭时一概不碰。
enum ScreenCapturePermission {
    /// 不会弹系统请求。
    static var isGranted: Bool { CGPreflightScreenCaptureAccess() }

    /// 让系统把 Peek 加入“屏幕录制”列表（首次会弹系统提示）。
    static func request() { _ = CGRequestScreenCaptureAccess() }

    static func openSystemSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
        else { return }
        NSWorkspace.shared.open(url)
    }
}

/// 一块显示器的冻结快照。
struct ScreenSnapshot {
    let displayID: CGDirectDisplayID
    /// 屏幕在全局 CG 坐标里的范围（点）。
    let bounds: CGRect
    let image: CGImage
    /// 像素 / 点。
    let scale: CGFloat
}

/// 一次截图会话用到的抓取结果：所有屏幕的快照加可抓取的窗口。
struct CaptureContext {
    let snapshots: [ScreenSnapshot]
    let scWindows: [CGWindowID: SCWindow]
}

enum ScreenCaptureService {
    /// 对每块屏幕抓一张原生像素快照，排除 Peek 自己的窗口（`keptWindowIDs` 里的贴图窗口除外，它们是屏幕上看得见的内容）。
    @MainActor
    static func captureAll(screens: [NSScreen], keeping keptWindowIDs: Set<CGWindowID> = []) async throws -> CaptureContext {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let own = content.windows.filter {
            $0.owningApplication?.processID == ownPID && !keptWindowIDs.contains($0.windowID)
        }
        var snapshots: [ScreenSnapshot] = []
        for screen in screens {
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
            else { continue }
            let id = CGDirectDisplayID(number.uint32Value)
            guard let display = content.displays.first(where: { $0.displayID == id }) else { continue }
            let scale = screen.backingScaleFactor
            let config = SCStreamConfiguration()
            config.width = Int((screen.frame.width * scale).rounded())
            config.height = Int((screen.frame.height * scale).rounded())
            config.captureResolution = .best
            config.showsCursor = false
            let filter = SCContentFilter(display: display, excludingWindows: own)
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            snapshots.append(
                ScreenSnapshot(
                    displayID: id, bounds: CGDisplayBounds(id), image: image,
                    scale: CGFloat(image.width) / max(screen.frame.width, 1)))
        }
        guard !snapshots.isEmpty else { throw CaptureError.noDisplay }
        var windows: [CGWindowID: SCWindow] = [:]
        for w in content.windows where w.owningApplication?.processID != ownPID { windows[w.windowID] = w }
        return CaptureContext(snapshots: snapshots, scWindows: windows)
    }

    /// 单窗口截图（含被遮挡的部分，不含阴影）。图的逻辑尺寸以返回像素 ÷ scale 为准。
    @MainActor
    static func captureWindow(_ window: SCWindow, scale: CGFloat) async throws -> CGImage {
        let config = SCStreamConfiguration()
        config.width = max(1, Int((window.frame.width * scale).rounded()))
        config.height = max(1, Int((window.frame.height * scale).rounded()))
        config.captureResolution = .best
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        let filter = SCContentFilter(desktopIndependentWindow: window)
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }

    enum CaptureError: Error { case noDisplay }
}

/// 窗口列表（从前到后）。窗口名不取，所以只需要边界信息。
enum ScreenshotWindowList {
    static func current() -> [ScreenshotWindowInfo] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]
        else { return [] }
        return list.compactMap { entry in
            guard let number = entry[kCGWindowNumber as String] as? UInt32,
                  let pid = entry[kCGWindowOwnerPID as String] as? Int32,
                  let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict)
            else { return nil }
            return ScreenshotWindowInfo(
                windowID: number, ownerPID: pid, bounds: bounds,
                layer: entry[kCGWindowLayer as String] as? Int ?? 0,
                alpha: entry[kCGWindowAlpha as String] as? Double ?? 1)
        }
    }
}
