import SwiftUI
import CoreImage
import Vision

struct GrayCard: View {
    let target: Bool
    var patch: CalibrationPatch? = nil
    static let context = CIContext()
    static func code(_ target: Bool, patch: CalibrationPatch? = nil) -> CGImage? {
        qrImage((target ? "PDT" : "PDR") + (patch.map { String($0.rawValue) } ?? ""))
    }
    static func qrImage(_ content: String) -> CGImage? {
        let f = CIFilter(name: "CIQRCodeGenerator")
        f?.setValue(Data(content.utf8), forKey: "inputMessage")
        f?.setValue("L", forKey: "inputCorrectionLevel")
        guard let i = f?.outputImage else { return nil }
        return context.createCGImage(i, from: i.extent)
    }
    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width*0.36, geo.size.height*0.69)
            ZStack {
                (patch ?? .midGray).color
                if let code = Self.code(target, patch: patch) {
                    Image(decorative: code, scale: 1).interpolation(.none).resizable()
                        .frame(width: side, height: side).padding(side*0.12).background(.white)
                        .position(x: geo.size.width*0.30, y: geo.size.height*0.50)
                }
            }
        }.accessibilityLabel((target ? L("调整屏") : L("参照屏")) + (patch ?? .midGray).name)
    }
}

struct CardReading {
    let point: CGPoint
    let rgb: PatchRGB
    var shape: CameraViewShape? = nil
    func sameView(as previous:Self) -> Bool {
        if let shape,let prior=previous.shape {return shape.matches(prior)}
        return hypot(point.x-previous.point.x,point.y-previous.point.y)<=0.06
    }
}

struct CardPair {
    let reference: CardReading
    let target: CardReading
    var patch: CalibrationPatch? = nil
    static func find(in image: CGImage) -> CardPair? {
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        guard (try? VNImageRequestHandler(cgImage: image).perform([request])) != nil else { return nil }
        var cards: [String: CardReading] = [:]
        for observation in request.results ?? [] {
            guard let code = observation.payloadStringValue, ["PDR", "PDT"].contains(String(code.prefix(3))) else { continue }
            guard let plane=try? MarkerPlane(observation.topLeft,observation.topRight,observation.bottomRight,observation.bottomLeft,units:1,image:image),
                  let (point,radius)=try? plane.region(x:1.5,y:0.5,half:0.23),
                  let value=try? PatchRGB.sample(image,at:point,radius:radius) else {continue}
            cards[code]=CardReading(point:point,rgb:value,shape:plane.shape)
        }
        guard cards.count == 2, let refCode = cards.keys.first(where: { $0.hasPrefix("PDR") }),
              let reference = cards[refCode], let target = cards["PDT" + refCode.dropFirst(3)] else { return nil }
        let suffix = refCode.dropFirst(3)
        let patch = Int(suffix).flatMap(CalibrationPatch.init(rawValue:))
        guard suffix.isEmpty || patch != nil else { return nil }
        return .init(reference: reference, target: target, patch: patch)
    }
    func agrees(with last: CardPair) -> Bool {
        guard patch == last.patch else { return false }
        for (current, previous) in [(reference.rgb, last.reference.rgb), (target.rgb, last.target.rgb)] {
            guard max(abs(current.r-previous.r), abs(current.g-previous.g), abs(current.b-previous.b)) < 0.035 else { return false }
        }
        let a = CameraSuggestion(reference: reference.rgb, target: target.rgb)
        let b = CameraSuggestion(reference: last.reference.rgb, target: last.target.rgb)
        return abs(log(a.relativeLight/b.relativeLight)) < 0.05 &&
            abs(log((reference.rgb.r/reference.rgb.b)/(last.reference.rgb.r/last.reference.rgb.b))) < 0.035 &&
            abs(log((target.rgb.r/target.rgb.b)/(last.target.rgb.r/last.target.rgb.b))) < 0.035
    }
}


struct CameraCard: View {
    @ObservedObject var camera: PhoneCamera
    let target: Bool
    var body: some View {
        Group {
            if let page=camera.profilePage {ProfileChart(page:page,target:target)}
            else {GrayCard(target:target,patch:camera.sequence?.expected)}
        }.transaction { $0.animation = nil }
    }
}
