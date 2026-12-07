import Foundation

struct ProfileResultRow: Identifiable {
    let id: Int, before: Double, after: Double
}

struct ProfileValidation {
    let rows: [ProfileResultRow]
    let decision: String
    let accepted: Bool

    static func evaluate(_ a:ProfileSamples,_ b:ProfileSamples,_ c:ProfileSamples,_ d:ProfileSamples) -> Self {
        var rows=[ProfileResultRow](), reason:String?, gainA=0.0,gainB=0.0,noiseTotal=0.0,count=0.0
        for (i,swatch) in ProfileSwatch.validation.enumerated() {
            let pairs=[a,b,c,d].map{$0.pairs[i]}
            let readings=pairs.map{ PatchMeasurement(patch:.midGray,pair:$0) }
            let errors=readings.map(\.colorDifference)
            let before=(errors[0]+errors[1])/2, after=(errors[2]+errors[3])/2
            rows.append(.init(id:i,before:before,after:after))
            let noise=zip(readings[0].chromaError,readings[1].chromaError).map{abs($0-$1)}.max() ?? 0
            for (p,q) in [(pairs[0],pairs[2]),(pairs[1],pairs[3])] {
                for (x,y) in [(p.reference,q.reference),(p.target,q.target)] where !x.sameView(as:y) {
                    reason=reason ?? L("屏幕的拍摄角度变化过大")
                }
                let ref=PatchMeasurement(patch:.midGray,pair:.init(reference:p.reference,target:q.reference))
                if ref.colorDifference>2 || abs(log(ref.relativeLight))>0.22 {
                    reason=reason ?? String(format:L("%@的参照色漂移 %.2f 个百分点，参照亮度变化 %+.0f%%"),swatch.name,ref.colorDifference,(ref.relativeLight-1)*100)
                }
            }
            if noise>2 {reason=reason ?? swatch.name+L("的两次基线波动过大")}
            let tolerance=min(0.75,max(0.35,1.30*noise))
            if max(errors[2]-errors[0],errors[3]-errors[1])>tolerance { reason=reason ?? swatch.name+L("色差超出容差") }
            let light=readings.map(\.relativeLight)
            let lightTolerance=min(0.075,max(0.045,1.25*abs(log(light[0]/light[1]))))
            if max(abs(log(light[2]/light[0])),abs(log(light[3]/light[1])))>lightTolerance {
                reason=reason ?? swatch.name+L("相对亮度变化超出容差")
            }
            if swatch.group == .yellow {gainA+=errors[0]-errors[2];gainB+=errors[1]-errors[3];noiseTotal+=noise;count+=1}
        }
        let floor=max(0.32,1.3*noiseTotal/count)
        if min(gainA,gainB)/count<=floor {reason=reason ?? L("黄色改善未在两种排列中都超过拍摄波动")}
        return .init(rows:rows,decision:reason.map{L("验证未通过，")+$0+L("。")} ?? L("三种黄色的平均色差经两种排列复测改善，保护色和相对亮度均在容差内。"),accepted:reason==nil)
    }
}

final class ProfileMatch {
    private let installer: ProfileInstall
    private var captures=[ProfilePage:ProfileSamples]()
    private var frames=[ProfileSamples]()
    var page = ProfilePage.training
    private(set) var conclusion:String?
    private(set) var result:ProfileValidation?
    private(set) var applied=false
    private let existing:URL?
    var file:URL? {installer.file ?? existing}
    init(_ installer:ProfileInstall, existing:URL? = nil) {
        self.installer=installer;self.existing=existing
        if existing != nil {page = .baseline}
    }

    func stop(_ reason:String) {
        guard conclusion == nil else {return}
        conclusion=installer.cancel() ? reason : reason+L(" 无法确认 ICC 已恢复，重新连接调整屏后会重试。")
    }

    func capture(_ samples:ProfileSamples) -> Bool {
        guard samples.page==page,conclusion==nil else {return false}
        if (page == .candidate || page == .repeatCandidate) && !installer.ready() {frames=[];return false}
        frames.append(samples)
        if frames.count>5 {frames.removeFirst()}
        guard frames.count==5 else {return false}
        let median=ProfileSamples.median(frames)
        // Each swatch needs three agreeing observations. A single noisy tile
        // must not discard valid observations of the eleven other swatches.
        for (i,center) in median.pairs.enumerated() {
            let mid=PatchMeasurement(patch:.midGray,pair:center)
            let stable=frames.filter { frame in
                let pair=frame.pairs[i], reading=PatchMeasurement(patch:.midGray,pair:pair)
                for (p,q) in [(pair.reference,center.reference),(pair.target,center.target)] {
                    if !p.sameView(as:q) || abs(log(p.rgb.luminance/q.rgb.luminance))>0.10 {return false}
                }
                return abs(log(reading.relativeLight/mid.relativeLight))<0.09 &&
                    zip(reading.chromaError,mid.chromaError).allSatisfy{abs($0-$1)<1.25}
            }
            guard stable.count>=3 else {return false}
        }
        captures[page]=median;frames=[]
        do {
            if page == .baseline { try installer.stage(captures[.training],existing:existing) }
            if page == .candidate {
                guard installer.cancel() else {throw ScaleFailure(text:L("两种排列之间无法确认已恢复原 ICC。"))}
            }
            if page == .repeatBaseline {
                // Require reproducible unadjusted readings in both spatial layouts.
                let a=captures[.baseline]!,b=captures[.repeatBaseline]!
                for i in a.pairs.indices {
                    let x=PatchMeasurement(patch:.midGray,pair:a.pairs[i]), y=PatchMeasurement(patch:.midGray,pair:b.pairs[i])
                    if zip(x.chromaError,y.chromaError).contains(where:{abs($0-$1)>2}) || abs(log(x.relativeLight/y.relativeLight))>0.12 {
                        stop(ProfileSwatch.validation[i].name+L("两次基线差异过大，请固定取景并避开反光。"));return true
                    }
                }
                try installer.stage(nil,existing:installer.file)
            }
            if page == .repeatCandidate {
                let check=ProfileValidation.evaluate(captures[.baseline]!,captures[.repeatBaseline]!,captures[.candidate]!,captures[.repeatCandidate]!)
                result=check
                if check.accepted {try installer.keep();applied=true;conclusion=L("已为调整屏保留黄色 ICC。")+check.decision}
                else {stop(check.decision)}
            } else { page=ProfilePage.captureOrder[page.step] }
        } catch {stop(error.localizedDescription)}
        return true
    }
}
