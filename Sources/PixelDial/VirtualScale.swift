import AppKit
import DisplayBridge

struct ScaleFailure: LocalizedError {
    let text: String
    var errorDescription: String? { text }
}

@MainActor
final class VirtualScale {
    private(set) var source: PDVirtualScreen?
    private(set) var target: ScreenInfo?
    private var origin = CGPoint.zero
    private(set) var logicalSize = CGSize.zero

    func start(on screen: ScreenInfo, width: Int, height: Int) async throws {
        guard source == nil, CGDisplayIsInMirrorSet(screen.id) == 0, displayKey(screen.id) == screen.key else {
            throw ScaleFailure(text: L("请先结束现有镜像，再试用自定义 HiDPI。"))
        }
        origin = CGDisplayBounds(screen.id).origin
        let rate = min(max(screen.current.cg.refreshRate > 0 ? screen.current.cg.refreshRate : 60, 24), 120)
        guard let vd = PDVirtualScreen.make(width: UInt(width), height: UInt(height), rate: rate, serial: CGDisplaySerialNumber(screen.id) ^ 0x5044) else {
            throw ScaleFailure(text: L("当前系统无法创建这个尺寸的虚拟屏。"))
        }
        target = screen
        source = vd
        logicalSize = .init(width: width, height: height)
        do {
            var desired: ScreenMode?
            for _ in 0..<24 {
                try await Task.sleep(nanoseconds: 100_000_000)
                guard source === vd, displayKey(screen.id) == screen.key else { throw ScaleFailure(text: L("显示器已断开。")) }
                desired = screenModes(vd.displayID).first { $0.retina && $0.width == width && $0.height == height }
                if desired != nil { break }
            }
            guard let desired, switchMode(vd.displayID, desired.cg),
                  configure({ CGConfigureDisplayMirrorOfDisplay($0, screen.id, vd.displayID) }) else {
                throw ScaleFailure(text: L("macOS 无法启用此 HiDPI 镜像。"))
            }
            try await Task.sleep(nanoseconds: 450_000_000)
            guard CGDisplayMirrorsDisplay(screen.id) == vd.displayID,
                  let current = CGDisplayCopyDisplayMode(vd.displayID), current.width == width, current.height == height,
                  current.pixelWidth == width * 2 else { throw ScaleFailure(text: L("系统未保留请求的 2× 模式。")) }
        } catch {
            _ = stop()
            throw error
        }
    }

    @discardableResult func stop() -> Bool {
        guard let screen = target, let vd = source else { return true }
        var success = true
        if CGDisplayIsOnline(screen.id) != 0, displayKey(screen.id) == screen.key,
           CGDisplayMirrorsDisplay(screen.id) == vd.displayID {
            success = configure { config in
                let unmirror = CGConfigureDisplayMirrorOfDisplay(config, screen.id, kCGNullDirectDisplay)
                guard unmirror == .success else { return unmirror }
                let mode = CGConfigureDisplayWithDisplayMode(config, screen.id, screen.current.cg, nil)
                guard mode == .success else { return mode }
                return CGConfigureDisplayOrigin(config, screen.id, Int32(origin.x), Int32(origin.y))
            }
        }
        source = nil
        target = nil
        return success
    }
}

