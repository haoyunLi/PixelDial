import SwiftUI
import Vision

struct ProfileSwatch {
    let name: String
    let rgb: SIMD3<Double>
    enum Group { case yellow, magenta, gray, control }
    let group: Group
    init(_ name: String, _ r: Double, _ g: Double, _ b: Double, _ group: Group = .yellow) {
        self.name = name; rgb = .init(r,g,b); self.group = group
    }
    static let training = [
        Self(L("琥珀黄"),0.78,0.58,0.29), Self(L("明黄"),0.78,0.75,0.32), Self(L("橄榄黄"),0.55,0.56,0.31),
        Self(L("浅黄"),0.80,0.77,0.52), Self(L("柠檬黄"),0.69,0.76,0.36), Self(L("金黄"),0.73,0.63,0.32),
        Self(L("稻草黄"),0.74,0.68,0.47), Self(L("赭黄"),0.58,0.50,0.28), Self(L("淡柠黄"),0.71,0.74,0.50),
        Self(L("深黄"),0.52,0.47,0.26), Self(L("暖黄"),0.81,0.69,0.42), Self(L("黄绿"),0.61,0.70,0.33)
    ]
    static let validation = [
        Self(L("黄色"),0.74,0.69,0.34), Self(L("浅金黄"),0.77,0.70,0.48), Self(L("柠黄"),0.67,0.71,0.37),
        Self(L("品红"),0.72,0.37,0.66,.magenta), Self(L("浅品红"),0.75,0.51,0.70,.magenta), Self(L("深品红"),0.57,0.33,0.52,.magenta),
        Self(L("深灰"),0.36,0.36,0.36,.gray), Self(L("中灰"),0.54,0.54,0.54,.gray), Self(L("浅灰"),0.70,0.70,0.70,.gray),
        Self(L("亮灰"),0.80,0.80,0.80,.gray), Self(L("红色"),0.73,0.35,0.35,.control), Self(L("绿色"),0.35,0.70,0.40,.control)
    ]
}

enum ProfilePage: Int, CaseIterable {
    case training, baseline, repeatBaseline, candidate, repeatCandidate
    // Compare each chart layout immediately before and after the profile switch.
    static let captureOrder: [Self] = [.training,.baseline,.candidate,.repeatBaseline,.repeatCandidate]
    var step: Int { Self.captureOrder.firstIndex(of:self)!+1 }
    var title: String {
        [L("采集十二种黄色"),L("测量独立验收色"),L("交换色块位置复核基线"),L("验证竖屏 ICC"),L("交换色块位置复核 ICC")][rawValue]
    }
    var colors: [ProfileSwatch] { self == .training ? ProfileSwatch.training : ProfileSwatch.validation }
    func index(at tile: Int) -> Int { self == .repeatBaseline || self == .repeatCandidate ? 11-tile : tile }
    func code(_ target: Bool, _ right: Bool) -> String {
        "PI\(rawValue)" + (target ? "T" : "R") + (right ? "B" : "A")
    }
}

struct ProfileChart: View {
    let page: ProfilePage, target: Bool
    var body: some View {
        GeometryReader { g in
            let s = min(g.size.width/5.15,g.size.height/2.3)
            let x = g.size.width/2-2.3*s, y = g.size.height/2-0.5*s
            ZStack {
                Color(.sRGB,white:0.48,opacity:1)
                ForEach(0..<12,id:\.self) { tile in
                    let rgb = page.colors[page.index(at:tile)].rgb
                    Color(.sRGB,red:rgb.x,green:rgb.y,blue:rgb.z)
                        .frame(width:s*0.51,height:s*0.51)
                        .position(x:x+(1.475+Double(tile%4)*0.55)*s,y:y+Double(tile/4)*0.55*s-0.05*s)
                }
                ForEach([false,true],id:\.self) { right in
                    if let qr = GrayCard.qrImage(page.code(target,right)) {
                        Image(decorative:qr,scale:1).interpolation(.none).resizable().frame(width:s,height:s)
                            .padding(s*0.115).background(.white)
                            .position(x:x+(right ? 4.1 : 0.5)*s,y:y+0.5*s)
                    }
                }
            }
        }.accessibilityLabel(page.title)
    }
}

struct ProfileSamples {
    let page: ProfilePage
    let pairs: [CardPair]

    static func scan(_ image: CGImage) -> (Self?,String) {
        let request = VNDetectBarcodesRequest(); request.symbologies = [.qr]
        guard (try? VNImageRequestHandler(cgImage:image).perform([request])) != nil else { return (nil,L("正在识别样张")) }
        var marks = [String:VNBarcodeObservation]()
        for mark in request.results ?? [] {
            if let code = mark.payloadStringValue,code.hasPrefix("PI") { marks[code] = mark }
        }
        guard let page = ProfilePage.allCases.first(where:{ page in
            [true,false].allSatisfy { marks[page.code($0,false)] != nil && marks[page.code($0,true)] != nil }
        }) else { return (nil,L("已识别 %@/4 个方码，请让两个图表清晰同框。", marks.count)) }
        func plane(_ target:Bool) throws -> MarkerPlane {
            let left=marks[page.code(target,false)]!,right=marks[page.code(target,true)]!
            let plane=try MarkerPlane(left.topLeft,right.topRight,right.bottomRight,left.bottomLeft,units:4.6,image:image)
            // Check the unused inner corners too. A degraded or mismatched QR
            // must not silently move a sample into a neighboring color.
            for (x,y,observed) in [(1.0,0.0,left.topRight),(1.0,1.0,left.bottomRight),(3.6,0.0,right.topLeft),(3.6,1.0,right.bottomLeft)] {
                let point=plane.projected(x,y), next=plane.projected(x+0.10,y)
                let dx=(point.x-observed.x)*Double(image.width),dy=(point.y-1+observed.y)*Double(image.height)
                let tolerance=max(2.5,hypot((point.x-next.x)*Double(image.width),(point.y-next.y)*Double(image.height)))
                guard hypot(dx,dy)<tolerance else {throw ScaleFailure(text:L("方码边缘不清晰，正在等待下一帧。"))}
            }
            return plane
        }
        let ref:MarkerPlane,target:MarkerPlane
        do {ref=try plane(false);target=try plane(true)} catch {return (nil,error.localizedDescription)}
        var result = [Int:CardPair]()
        for tile in 0..<12 {
            func read(_ plane:MarkerPlane) throws -> CardReading {
                let (center,radius)=try plane.region(x:1.475+Double(tile%4)*0.55,y:Double(tile/4)*0.55-0.05,half:0.19)
                return .init(point:center,rgb:try PatchRGB.sample(image,at:center,radius:radius),shape:plane.shape)
            }
            do { result[page.index(at:tile)] = try .init(reference:read(ref),target:read(target)) }
            catch { return (nil,page.colors[page.index(at:tile)].name+L("取样失败。")+error.localizedDescription) }
        }
        return (.init(page:page,pairs:(0..<12).map{result[$0]!}),L("已读到全部 12 组同框色块"))
    }

    static func median(_ frames: [Self]) -> Self {
        func center(_ values:[Double]) -> Double { values.sorted()[values.count/2] }
        let pairs = frames[0].pairs.indices.map { i -> CardPair in
            func read(_ target: Bool) -> CardReading {
                let entries = frames.map { target ? $0.pairs[i].target : $0.pairs[i].reference }
                return .init(point:entries[entries.count/2].point,
                             rgb:.init(r:center(entries.map(\.rgb.r)),g:center(entries.map(\.rgb.g)),b:center(entries.map(\.rgb.b))),shape:entries[entries.count/2].shape)
            }
            return .init(reference:read(false),target:read(true))
        }
        return .init(page:frames[0].page,pairs:pairs)
    }
}
