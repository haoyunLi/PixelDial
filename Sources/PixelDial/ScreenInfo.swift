import AppKit
import CoreGraphics

typealias DisplayID = CGDirectDisplayID

struct ScreenMode: Identifiable {
    let cg: CGDisplayMode
    var id: Int32 { cg.ioDisplayModeID }
    var width: Int { cg.width }
    var height: Int { cg.height }
    var retina: Bool { cg.pixelWidth > width && cg.pixelHeight > height }
    var size: String { "\(width) × \(height)" }
    var rate: String {
        let hz = cg.refreshRate
        return hz > 0 ? "\(hz.formatted(.number.precision(.fractionLength(0...2)))) Hz" : L("系统自适应")
    }
    var label: String { "\(size) · \(rate)" }
}

func screenModes(_ id: DisplayID) -> [ScreenMode] {
    let options = [kCGDisplayShowDuplicateLowResolutionModes as String: true] as CFDictionary
    let modes = CGDisplayCopyAllDisplayModes(id, options) as? [CGDisplayMode] ?? []
    var seen = Set<String>()
    let current = CGDisplayCopyDisplayMode(id)
    let ordered = (current.map { [$0] } ?? []) + modes.filter { $0.isUsableForDesktopGUI() }
    return ordered.compactMap { raw in
        let mode = ScreenMode(cg: raw)
        let key = "\(mode.label):\(raw.pixelWidth)x\(raw.pixelHeight)"
        return seen.insert(key).inserted ? mode : nil
    }.sorted { ($0.width, $0.height, $0.cg.refreshRate) > ($1.width, $1.height, $1.cg.refreshRate) }
}

func displayKey(_ id: DisplayID) -> String? {
    guard let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return nil }
    return CFUUIDCreateString(nil, uuid) as String
}

extension NSScreen {
    var displayID: DisplayID { (deviceDescription[.init("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0 }
}

struct ScreenInfo: Identifiable {
    let id: DisplayID
    let key: String
    let name: String
    let profile: String
    let isBuiltIn: Bool
    let current: ScreenMode
    let modes: [ScreenMode]
    var portrait: Bool { current.height > current.width }
    var positionName: String { isBuiltIn ? L("内建屏") : portrait ? L("竖屏") : L("横屏") }
    var title: String { "\(name) · \(positionName)" }

    static func connected() -> [ScreenInfo] {
        NSScreen.screens.compactMap { screen in
            let id = screen.displayID
            guard id != 0, let current = CGDisplayCopyDisplayMode(id), let key = displayKey(id) else { return nil }
            return ScreenInfo(id: id, key: key, name: screen.localizedName, profile: screen.colorSpace?.localizedName ?? L("系统默认"),
                              isBuiltIn: CGDisplayIsBuiltin(id) != 0, current: ScreenMode(cg: current), modes: screenModes(id))
        }
    }
}

func configure(_ change: (CGDisplayConfigRef) -> CGError) -> Bool {
    var config: CGDisplayConfigRef?
    guard CGBeginDisplayConfiguration(&config) == .success, let config else { return false }
    guard change(config) == .success else { CGCancelDisplayConfiguration(config); return false }
    return CGCompleteDisplayConfiguration(config, .forSession) == .success
}

func switchMode(_ id: DisplayID, _ mode: CGDisplayMode) -> Bool {
    configure { CGConfigureDisplayWithDisplayMode($0, id, mode, nil) }
}

