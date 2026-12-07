import Foundation

struct ColorGains: Codable, Equatable {
    let r: Double, g: Double, b: Double
    var tones: ChannelTones?
    static let identity = Self(r:1,g:1,b:1)

    /// Estimate a common chromatic bias. Subtracting the mean log ratio removes
    /// per-patch exposure, including different brightness ratios at different gray levels.
    static func estimate(_ samples: [(PatchRGB, PatchRGB)]) -> Self {
        guard !samples.isEmpty else { return .identity }
        let offsets = samples.map { ref, target -> [Double] in
            let logs = zip(ref.linearChannels,target.linearChannels).map { log(max($0,0.00001)/max($1,0.00001)) }
            let common = logs.reduce(0,+)/3
            return logs.map { $0-common }
        }
        let fit = (0..<3).map { ch -> Double in
            let sorted = offsets.map { $0[ch] }.sorted(), n = sorted.count
            return (sorted[n/2]+sorted[(n-1)/2])/2
        }
        guard fit.max()! - fit.min()! > 0.022 else { return .identity }
        // A bounded step in output code values, with near-unity neutral midtone luminance.
        let weighted = 0.2126*fit[0]+0.7152*fit[1]+0.0722*fit[2]
        let gains = fit.map { exp(min(0.045,max(-0.045,0.34*($0-weighted)))) }
        return .init(r:gains[0],g:gains[1],b:gains[2])
    }

    func adding(_ step: Self) -> Self {
        func bounded(_ gain: Double) -> Double { min(1.13,max(0.87,gain)) }
        return .init(r:bounded(r*step.r),g:bounded(g*step.g),b:bounded(b*step.b),tones:tones)
    }

    func transform(_ original: RGBTable) -> RGBTable {
        let table = tones?.remap(original) ?? original
        guard self != .identity else { return table }
        func channel(_ input: [Float], _ gain: Double) -> [Float] {
            let g = Float(gain), knee: Float = 0.80
            return input.map { x in
                if g <= 1 || x <= knee { return x*g }
                return knee*g + (x-knee)*(1-knee*g)/(1-knee)
            }
        }
        return .init(red:channel(table.red,r),green:channel(table.green,g),blue:channel(table.blue,b))
    }
}


/// Two movable interior knots per channel. Fixed black and white endpoints and
/// the bounds on knot travel keep the input remapping continuous and monotone.
struct ChannelTones: Equatable, Codable {
    struct Knots: Equatable, Codable {
        var low = 0.0, high = 0.0
        static func basis(_ x: Double) -> (Double, Double) {
            if x < 0.36 { return (x/0.36, 0) }
            if x > 0.70 { return (0, (1-x)/0.30) }
            let t = (x-0.36)/0.34
            return (1-t, t)
        }
        func remap(_ values: [Float]) -> [Float] {
            guard values.count >= 2, low != 0 || high != 0 else { return values }
            let end = values.count-1
            return values.indices.map { i in
                let x = Double(i)/Double(end), (a,b) = Self.basis(x)
                let u = min(1,max(0,x + a*low + b*high))*Double(end)
                let j = Int(u), t = Float(u-Double(j))
                return values[j] + (values[min(end,j+1)]-values[j])*t
            }
        }
    }
    var red = Knots(), green = Knots(), blue = Knots()

    func remap(_ t: RGBTable) -> RGBTable {
        .init(red:red.remap(t.red),green:green.remap(t.green),blue:blue.remap(t.blue))
    }

    /// Fit all colors together, weighting the selected hue and neutral grays.
    /// The log exposure component is removed before fitting. The two-parameter
    /// ridge fit limits spill into other colors that share these input levels.
    func fitted(to report: SequenceReport, focus: CalibrationPatch) -> Self {
        func fit(_ channel: Int, from old: Knots) -> Knots {
            var aa = 1.2, bb = 1.2, ab = 0.0, ay = 0.0, by = 0.0
            for reading in report.readings {
                let ref = reading.pair.reference.rgb.linearChannels
                let target = reading.pair.target.rgb.linearChannels
                let ratios = zip(ref,target).map { log(max($0,1e-6)/max($1,1e-6)) }
                let weights = zip(target,[0.2126,0.7152,0.0722]).map(*)
                let common = zip(ratios,weights).map(*).reduce(0,+)/weights.reduce(0,+)
                let p = reading.patch.rgb, x = [p.r,p.g,p.b][channel]
                let shift = max(-0.055,min(0.055,0.32*x*(ratios[channel]-common)))
                let (a,b) = Knots.basis(x)
                let w = reading.patch == focus ? 5.0 : reading.patch.isGray ? 2.2 : 1.0
                aa += w*a*a; bb += w*b*b; ab += w*a*b
                ay += w*a*shift; by += w*b*shift
            }
            let determinant = aa*bb-ab*ab
            func advance(_ value: Double, _ delta: Double) -> Double {
                min(0.06,max(-0.06,value+min(0.028,max(-0.028,delta))))
            }
            return .init(low:advance(old.low,(bb*ay-ab*by)/determinant),
                         high:advance(old.high,(aa*by-ab*ay)/determinant))
        }
        return .init(red:fit(0,from:red),green:fit(1,from:green),blue:fit(2,from:blue))
    }
}
