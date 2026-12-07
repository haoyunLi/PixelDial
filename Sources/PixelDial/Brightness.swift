import AppKit
import DisplayBridge

enum BrightnessRoute: Equatable {
    case system, ddc(Int), software

    var name: String {
        switch self {
        case .system: return L("系统背光")
        case .ddc: return L("DDC/CI 硬件背光")
        case .software: return L("软件调暗")
        }
    }
}

struct BrightnessReading: Equatable {
    var fraction: Double
    let route: BrightnessRoute
}

enum Brightness {
    static let queue = DispatchQueue(label: "local.pixeldial.hardware", qos: .userInitiated)

    private static func command(_ id: DisplayID, _ arguments: [String]) -> String? {
        guard let helper = Bundle.main.url(forAuxiliaryExecutable: "m1ddc")
                ?? Bundle.main.resourceURL?.appendingPathComponent("m1ddc") else { return nil }
        let task = Process(), output = Pipe()
        task.executableURL = helper
        task.arguments = ["display", "id=\(id)"] + arguments
        task.standardOutput = output
        task.standardError = FileHandle.nullDevice
        do { try task.run() } catch { return nil }
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global().async { task.waitUntilExit(); done.signal() }
        if done.wait(timeout: .now() + 3) == .timedOut {
            if task.isRunning { kill(task.processIdentifier, SIGKILL) }
            return nil
        }
        guard task.terminationStatus == 0 else { return nil }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func read(id: DisplayID, key: String, software: Double) -> BrightnessReading? {
        guard CGDisplayIsOnline(id) != 0, displayKey(id) == key else { return nil }
        var v: Float = 0
        if PDReadBacklight(id, &v) { return .init(fraction: Double(v), route: .system) }
        if CGDisplayIsBuiltin(id) == 0,
           let cur = command(id, ["get","luminance"]).flatMap(Int.init),
           let max = command(id, ["max","luminance"]).flatMap(Int.init), max > 0, (0...max).contains(cur) {
            return .init(fraction: Double(cur) / Double(max), route: .ddc(max))
        }
        return .init(fraction: software, route: .software)
    }

    static func write(_ state: BrightnessReading, id: DisplayID, key: String) -> Bool {
        guard CGDisplayIsOnline(id) != 0, displayKey(id) == key else { return false }
        let value = min(1, max(0, state.fraction))
        switch state.route {
        case .system: return PDWriteBacklight(id, Float(value))
        case let .ddc(maximum):
            return command(id, ["set", "luminance", String(Int((value * Double(maximum)).rounded()))]) != nil
        case .software: return false
        }
    }
}

@MainActor
final class Dimmer {
    private var windows: [DisplayID: NSWindow] = [:]
    private(set) var levels: [DisplayID: Double] = [:]

    func set(_ fraction: Double, on screen: NSScreen) {
        let id = screen.displayID
        levels[id] = fraction
        if fraction >= 0.999 {
            windows.removeValue(forKey: id)?.orderOut(nil)
            return
        }
        let w = windows[id] ?? NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        w.backgroundColor = .black
        w.isOpaque = false
        w.hasShadow = false
        w.ignoresMouseEvents = true
        w.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue - 1)
        w.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        w.alphaValue = (1 - fraction) * 0.88
        w.setFrame(screen.frame, display: true)
        w.orderFrontRegardless()
        windows[id] = w
    }

    func reconcile() {
        for id in Array(levels.keys) {
            if let screen = NSScreen.screens.first(where: { $0.displayID == id }) { windows[id]?.setFrame(screen.frame, display: true) }
            else { windows.removeValue(forKey: id)?.orderOut(nil); levels[id] = nil }
        }
    }
}

