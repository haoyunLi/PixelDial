import SwiftUI

enum CalibrationPatch: Int, CaseIterable, Identifiable {
    case darkGray, midGray, lightGray, red, green, blue, cyan, magenta, yellow

    var id: Int { rawValue }
    var name: String {
        switch self {
        case .darkGray: return L("深灰")
        case .midGray: return L("中灰")
        case .lightGray: return L("浅灰")
        case .red: return L("红色")
        case .green: return L("绿色")
        case .blue: return L("蓝色")
        case .cyan: return L("青色")
        case .magenta: return L("品红")
        case .yellow: return L("黄色")
        }
    }
    var isGray: Bool { self == .darkGray || self == .midGray || self == .lightGray }
    var rgb: PatchRGB {
        // Keep headroom at both ends of the camera's SDR output.
        switch self {
        case .darkGray: return .init(r: 0.36, g: 0.36, b: 0.36)
        case .midGray: return .init(r: 0.62, g: 0.62, b: 0.62)
        case .lightGray: return .init(r: 0.80, g: 0.80, b: 0.80)
        case .red: return .init(r: 0.73, g: 0.35, b: 0.35)
        case .green: return .init(r: 0.35, g: 0.70, b: 0.40)
        case .blue: return .init(r: 0.37, g: 0.44, b: 0.75)
        case .cyan: return .init(r: 0.34, g: 0.70, b: 0.70)
        case .magenta: return .init(r: 0.72, g: 0.37, b: 0.66)
        case .yellow: return .init(r: 0.74, g: 0.69, b: 0.34)
        }
    }
    var color: Color { Color(.sRGB, red: rgb.r, green: rgb.g, blue: rgb.b) }
}

struct PatchMeasurement: Identifiable {
    let patch: CalibrationPatch
    let pair: CardPair
    var id: CalibrationPatch { patch }
    var relativeLight: Double { pair.target.rgb.luminance / pair.reference.rgb.luminance }
    var redBlueShift: Double {
        let a = pair.reference.rgb, b = pair.target.rgb
        return log((b.r/b.b)/(a.r/a.b))
    }

    /// Signed differences in linear camera RGB shares. A common exposure multiplier cancels.
    var chromaError: [Double] {
        let a = pair.reference.rgb.linearChannels, b = pair.target.rgb.linearChannels
        let sa = a.reduce(0,+), sb = b.reduce(0,+)
        return zip(a,b).map { 100 * ($0/sa - $1/sb) }
    }
    var colorDifference: Double { chromaError.map(abs).max() ?? 0 }

}

struct ColorSequence {
    private(set) var readings: [PatchMeasurement] = []
    var expected: CalibrationPatch? { CalibrationPatch(rawValue: readings.count) }

    @discardableResult mutating func record(_ pair: CardPair) -> Bool {
        guard let expected, pair.patch == expected else { return false }
        readings.append(.init(patch: expected, pair: pair))
        return true
    }

    var report: SequenceReport? {
        guard expected == nil else { return nil }
        return SequenceReport(readings: readings)
    }
}

struct SequenceReport {
    let readings: [PatchMeasurement]
    let suggestion: CameraSuggestion
    let colorDisagreement: Bool

    fileprivate init(readings: [PatchMeasurement]) {
        self.readings = readings
        let gray = readings.filter(\.patch.isGray)
        let colors = readings.filter { !$0.patch.isGray }
        // Three gray levels keep a single noisy or atypical tone from setting the trim.
        let light = gray.map(\.relativeLight).sorted()[1]
        let cast = gray.map(\.redBlueShift).sorted()[1]
        let opposite = colors.filter { $0.redBlueShift * cast < 0 && abs($0.redBlueShift) >= 0.012 }
        colorDisagreement = abs(cast) >= 0.012 && opposite.count > colors.count/2
        let samples = (readings + gray).map { ($0.pair.reference.rgb,$0.pair.target.rgb) }
        suggestion = CameraSuggestion(relativeLight: light, color: colorDisagreement ? .identity : .estimate(samples))
    }

    var mostDifferent: PatchMeasurement? {
        readings.filter { !$0.patch.isGray }.max { $0.colorDifference < $1.colorDifference }
    }
}

