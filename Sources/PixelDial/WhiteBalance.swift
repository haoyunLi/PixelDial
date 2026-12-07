import AppKit

struct RGBTable: Codable {
    var red: [Float]
    var green: [Float]
    var blue: [Float]

    static func read(_ id: DisplayID) -> RGBTable? {
        let cap = CGDisplayGammaTableCapacity(id)
        guard (2...65536).contains(cap) else { return nil }
        var red = [Float](repeating: 0, count: Int(cap)), green = red, blue = red
        var count: UInt32 = 0
        guard CGGetDisplayTransferByTable(id, cap, &red, &green, &blue, &count) == .success, count > 1, count <= cap else { return nil }
        return .init(red: Array(red.prefix(Int(count))), green: Array(green.prefix(Int(count))), blue: Array(blue.prefix(Int(count))))
    }

    // Relative RGB gains applied to the installed calibration curve. The value
    // is a visual trim, so the UI deliberately does not assign it a Kelvin unit.
    func trimmed(_ amount: Double) -> RGBTable {
        let v = Float(min(1, max(-1, amount)))
        let r = 1 + min(0, v) * 0.24
        let b = 1 - max(0, v) * 0.28
        let g = 1 - abs(v) * 0.075
        return .init(red: red.map { $0 * r }, green: green.map { $0 * g }, blue: blue.map { $0 * b })
    }

    func matches(_ other: RGBTable) -> Bool {
        func near(_ a: [Float], _ b: [Float]) -> Bool {
            a.count == b.count && zip(a,b).allSatisfy { abs($0 - $1) < 0.002 }
        }
        return near(red, other.red) && near(green, other.green) && near(blue, other.blue)
    }

    func apply(_ id: DisplayID) -> Bool {
        guard red.count > 1, red.count == green.count, red.count == blue.count else { return false }
        return CGSetDisplayTransferByTable(id, UInt32(red.count), red, green, blue) == .success
    }
}

final class WhiteBalance {
    private struct SavedCurve: Codable { let base: RGBTable; let result: RGBTable }
    private struct Preview: Codable {
        let before: RGBTable, proposed: SavedCurve, gains: ColorGains
    }
    private let defaults = UserDefaults.standard
    private var curves: [String: SavedCurve] = [:]

    func value(_ screen: ScreenInfo) -> Double { defaults.double(forKey: "warmth." + screen.key) }

    func gains(_ screen: ScreenInfo) -> ColorGains {
        guard let data = defaults.data(forKey:"gains."+screen.key),
              let gains = try? JSONDecoder().decode(ColorGains.self,from:data) else { return .identity }
        return gains
    }
    private func source(for screen: ScreenInfo, live: RGBTable) -> RGBTable {
        let previous = curves[screen.key] ?? defaults.data(forKey: "curve."+screen.key)
            .flatMap { try? JSONDecoder().decode(SavedCurve.self, from: $0) }
        if let previous, previous.result.matches(live) { return previous.base }
        return live
    }

    func preview(_ gains: ColorGains, screen: ScreenInfo) -> Bool {
        let key = "colorTrial."+screen.key
        guard defaults.data(forKey:key) == nil, displayKey(screen.id) == screen.key,
              let live = RGBTable.read(screen.id) else { return false }
        let base = source(for:screen,live:live)
        let result = gains.transform(base.trimmed(value(screen)))
        let preview = Preview(before:live,proposed:.init(base:base,result:result),gains:gains)
        guard let record = try? JSONEncoder().encode(preview) else { return false }
        // Journal the confirmed physical table before the first provisional write.
        defaults.set(record,forKey:key)
        if result.apply(screen.id) { return true }
        _ = resolvePreview(on:screen,keep:false)
        return false
    }

    func resolvePreview(on screen: ScreenInfo, keep: Bool) -> Bool {
        let key = "colorTrial."+screen.key
        guard let data = defaults.data(forKey:key) else { return !keep }
        guard let preview = try? JSONDecoder().decode(Preview.self,from:data),
              displayKey(screen.id) == screen.key, let live = RGBTable.read(screen.id) else { return false }
        if keep {
            guard preview.proposed.result.matches(live),
                  let saved = try? JSONEncoder().encode(preview.proposed),
                  let color = try? JSONEncoder().encode(preview.gains) else { return false }
            curves[screen.key] = preview.proposed
            defaults.set(saved,forKey:"curve."+screen.key)
            defaults.set(color,forKey:"gains."+screen.key)
        } else if live.matches(preview.proposed.result) && gains(screen) != preview.gains {
            guard preview.before.apply(screen.id) else { return false }
        } else if !live.matches(preview.before) && !live.matches(preview.proposed.result) {
            // Another owner replaced the table. Drop the stale trial without overwriting it.
            defaults.removeObject(forKey:key)
            return false
        }
        defaults.removeObject(forKey:key)
        return true
    }

    func set(_ amount: Double, screen: ScreenInfo, color: ColorGains? = nil) -> Bool {
        guard displayKey(screen.id) == screen.key, let live = RGBTable.read(screen.id) else { return false }
        let key = "curve." + screen.key
        let base = source(for:screen,live:live)
        let gains = color ?? gains(screen)
        let result = gains.transform(base.trimmed(amount))
        guard live.matches(result) || result.apply(screen.id) else { return false }
        if amount == 0 && gains == .identity {
            curves[screen.key] = nil
            defaults.removeObject(forKey: key)
        } else {
            let saved = SavedCurve(base: base, result: result)
            curves[screen.key] = saved
            if let data = try? JSONEncoder().encode(saved) { defaults.set(data, forKey: key) }
        }
        if let color, let data = try? JSONEncoder().encode(color) { defaults.set(data,forKey:"gains."+screen.key) }
        defaults.set(amount, forKey: "warmth." + screen.key)
        return true
    }

    func releaseScreens(_ screens: [ScreenInfo]) {
        for screen in screens {
            if let saved = curves[screen.key], let live = RGBTable.read(screen.id), saved.result.matches(live),
               saved.base.apply(screen.id) {
                defaults.removeObject(forKey: "curve." + screen.key)
            }
        }
        curves.removeAll()
    }
}

