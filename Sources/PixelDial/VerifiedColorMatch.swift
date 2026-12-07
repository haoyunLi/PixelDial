import Foundation

extension SequenceReport {
    var meanError: Double { readings.map(\.colorDifference).reduce(0,+)/Double(readings.count) }

    func drift(from other: Self) -> String? {
        var referenceDrift = 0.0
        for (x,y) in zip(readings,other.readings) {
            let a = x.pair.reference, b = y.pair.reference
            for (p,q) in [(a,b),(x.pair.target,y.pair.target)] {
                if !p.sameView(as:q) { return x.patch.name + L("的拍摄角度变化过大，请正对两屏重测。") }
            }
            let lightRatio = a.rgb.luminance/b.rgb.luminance
            if abs(log(lightRatio)) > 0.36 {
                return String(format:L("%@参照亮度读数变为上一遍的 %.0f%%，请保持环境光稳定后重测。"),x.patch.name,100*lightRatio)
            }
            let ca = a.rgb.linearChannels, cb = b.rgb.linearChannels
            let sa = ca.reduce(0,+), sb = cb.reduce(0,+)
            let drift = zip(ca,cb).map { 100*abs($0/sa-$1/sb) }.max() ?? 0
            if drift > 4 { return String(format:L("%@参照色偏移 %.1f 个百分点，请保持取景和环境光稳定后重测。"),x.patch.name,drift) }
            referenceDrift += drift
        }
        let mean = referenceDrift / Double(readings.count)
        return mean >= 1.8 ? String(format:L("参照色平均漂移 %.1f 个百分点，请保持环境光稳定后重测。"),mean) : nil
    }
}

/// One instance per live camera connection. Only verified trials become the
/// starting point of the next proposal. No brightness route is exposed here.
final class VerifiedColorMatch {
    typealias Stage = (ColorGains) -> Bool
    typealias Resolve = (_ keep: Bool) -> Bool
    private let stage: Stage, resolve: Resolve
    private(set) var phase = L("测量初始九色")
    private(set) var baseline: SequenceReport?, best: SequenceReport?, lastTrial: SequenceReport?
    private(set) var attempts = 0, kept = 0, threshold = 0.0
    private(set) var conclusion: String?
    private(set) var lastDecision: String?
    private var noise: [Double] = [], grayLightTolerance: [Double] = []
    private var gains: ColorGains
    private var pending: ColorGains?
    private var focus: CalibrationPatch?
    private var rejected = Set<CalibrationPatch>()

    init(initial: ColorGains, stage: @escaping Stage, resolve: @escaping Resolve) {
        gains = initial; self.stage = stage; self.resolve = resolve
    }

    func cancel() {
        if pending != nil {
            let restored = resolve(false)
            pending = nil
            conclusion = restored ? L("已停止，保留上次确认的颜色。") : L("已停止，无法确认当前屏幕曲线，请检查显示器连接。")
        }
    }

    /// True when the camera should capture another complete sweep.
    func consume(_ report: SequenceReport) -> Bool {
        guard conclusion == nil else { return false }
        guard let first = baseline else {
            baseline = report; phase = L("原设置重复测量"); return true
        }
        if let drift = report.drift(from:first) {
            if pending != nil, !resolve(false) { conclusion = L("参照读数变化，无法确认调整屏曲线已恢复。") }
            else { conclusion = drift }
            pending = nil
            return false
        }
        if best == nil {
            noise = zip(first.readings,report.readings).map { x,y in
                zip(x.chromaError,y.chromaError).map { abs($0-$1) }.max() ?? 0
            }
            grayLightTolerance = zip(first.readings,report.readings).prefix(3).map { a,b in
                min(0.10,max(0.055,1.5*abs(log(a.relativeLight/b.relativeLight))))
            }
            threshold = max(0.16,1.35*noise.reduce(0,+)/Double(noise.count))
            guard threshold < 1.25, (noise.max() ?? 0) < 2.8 else {
                conclusion = L("同一设置的两次读数波动过大。请固定手机、避开反光后重测。"); return false
            }
            baseline = report; best = report
        } else if let trial = pending, let previous = best {
            lastTrial = report
            func withinLimits(_ original: SequenceReport) -> Bool {
                zip(original.readings,report.readings).enumerated().allSatisfy { i,pair in
                    let allowed = max(pair.0.patch.isGray ? 0.42 : 0.65,1.5*noise[i])
                    return pair.1.colorDifference-pair.0.colorDifference <= allowed
                }
            }
            let focusImproved = focus.map {
                let i = $0.rawValue
                return previous.readings[i].colorDifference-report.readings[i].colorDifference > max(0.24,noise[i])
            } ?? true
            let lightStable = zip(first.readings,report.readings).prefix(3).enumerated().allSatisfy { i,pair in
                abs(log(pair.1.relativeLight/pair.0.relativeLight)) <= grayLightTolerance[i]
            }
            let gain = previous.meanError-report.meanError
            let keep: Bool
            let label = focus.map { $0.name+L("优先") } ?? L("整体校正")
            if !lightStable { keep = false; lastDecision = label+L("已撤回，灰阶亮度变化超出容差。") }
            else if gain <= threshold { keep = false; lastDecision = label+L("已撤回，平均改善未超过拍摄波动门槛。") }
            else if !focusImproved { keep = false; lastDecision = label+L("已撤回，目标颜色改善不足。") }
            else if !withinLimits(previous) || !withinLimits(first) { keep = false; lastDecision = label+L("已撤回，其他样张出现超出容差的偏色。") }
            else { keep = true; lastDecision = label+L("通过九色复测。") }
            guard resolve(keep) else {
                cancel(); lastDecision = nil
                conclusion = L("系统曲线发生变化，无法确认本次设置。请检查调整屏后再测。"); return false
            }
            pending = nil
            if keep { gains = trial; best = report; kept += 1 }
            else if let focus { rejected.insert(focus) }
        }
        guard let best else { return false }
        guard attempts < 3 else {
            _ = finish()
            conclusion = L("已完成三轮试调。") + (conclusion ?? "")
            return false
        }
        var trial = gains
        focus = nil
        if attempts == 0 { trial = gains.adding(best.suggestion.color) }
        if trial == gains {
            let colors = best.readings.filter {
                !$0.patch.isGray && !rejected.contains($0.patch) && $0.colorDifference > max(0.7,2*noise[$0.patch.rawValue])
            }
            guard let worst = colors.max(by: { $0.colorDifference < $1.colorDifference }) else { return finish() }
            focus = worst.patch
            let tones = (gains.tones ?? .init()).fitted(to:best,focus:worst.patch)
            trial.tones = tones == ChannelTones() ? nil : tones
        }
        guard trial != gains else { return finish() }
        guard stage(trial) else { conclusion = L("系统无法试用新的曲线，已停止。"); return false }
        pending = trial; attempts += 1
        phase = L("第 %@ 轮复测 · ", attempts) + (focus.map { $0.name + L("优先") } ?? L("整体偏色"))
        return true
    }

    private func finish() -> Bool {
        conclusion = kept == 0 ? L("保留原设置。未测得可确认的进一步改善。") : L("已保留经复测改善的设置，共 %@ 轮。", kept)
        return false
    }
}
