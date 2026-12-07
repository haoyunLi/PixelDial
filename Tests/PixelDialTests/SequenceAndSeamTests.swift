import XCTest
import CoreGraphics
@testable import PixelDial

final class SequenceAndSeamTests: XCTestCase {
    private func canvas(_ w: Int, _ h: Int) throws -> CGContext {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w*4,
                                   space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        ctx.interpolationQuality = .none
        return ctx
    }

    private func photograph(_ left: CalibrationPatch, _ right: CalibrationPatch) throws -> CGImage {
        let ctx = try canvas(1000,420)
        for (index, patch) in [left,right].enumerated() {
            let x = index*500
            let rgb = patch.rgb
            ctx.setFillColor(red:rgb.r,green:rgb.g,blue:rgb.b,alpha:1)
            ctx.fill(.init(x:x,y:0,width:500,height:420))
            ctx.setFillColor(gray:1,alpha:1); ctx.fill(.init(x:x+30,y:115,width:190,height:190))
            ctx.draw(try XCTUnwrap(GrayCard.code(index == 1,patch:patch)), in:.init(x:x+50,y:135,width:150,height:150))
        }
        return try XCTUnwrap(ctx.makeImage())
    }

    func testAllNinePatchesThroughVisionAndSequence() throws {
        var run = ColorSequence()
        for patch in CalibrationPatch.allCases {
            XCTAssertNil(run.report)
            let pair = try XCTUnwrap(CardPair.find(in: photograph(patch,patch)))
            XCTAssertEqual(pair.patch,patch)
            XCTAssertTrue(run.record(pair))
            XCTAssertFalse(run.record(pair))
        }
        let report = try XCTUnwrap(run.report)
        XCTAssertEqual(report.readings.count,9)
        XCTAssertEqual(report.suggestion.color,.identity)
    }
    func testOnlyLuminanceChangesOnAllNineCardsLeaveRGBAlone() throws {
        var run = ColorSequence()
        for patch in CalibrationPatch.allCases {
            let ref = patch.rgb, linear = ref.linearChannels
            func encoded(_ v: Double) -> Double { v <= 0.0031308 ? v*12.92 : 1.055*pow(v,1/2.4)-0.055 }
            let ratio = patch == .darkGray ? 0.45 : 0.74
            let b = linear.map { encoded($0*ratio) }
            let target = PatchRGB(r:b[0],g:b[1],b:b[2])
            XCTAssertTrue(run.record(.init(reference:.init(point:.zero,rgb:ref),target:.init(point:.zero,rgb:target),patch:patch)))
        }
        XCTAssertEqual(try XCTUnwrap(run.report).suggestion.color,.identity)
    }

    func testIndependentGreenCorrectionIsMonotoneThroughHighlights() {
        let ref = PatchRGB(r:0.55,g:0.55,b:0.55), target = PatchRGB(r:0.55,g:0.64,b:0.55)
        let step = ColorGains.estimate([(ref,target)])
        XCTAssertLessThan(step.g,step.r)
        let ramp = (0...100).map { Float($0)/100 }
        let table = step.transform(.init(red:ramp,green:ramp,blue:ramp))
        for c in [table.red,table.green,table.blue] {
            XCTAssertEqual(c.first,0); XCTAssertLessThanOrEqual(c.last!,1)
            XCTAssertTrue(zip(c,c.dropFirst()).allSatisfy { $0 <= $1 })
        }
    }
    func testMixedAndOutOfOrderMarkersCannotAdvance() throws {
        XCTAssertNil(try CardPair.find(in: photograph(.blue,.red)))
        let pair = try XCTUnwrap(CardPair.find(in: photograph(.blue,.blue)))
        var run = ColorSequence()
        XCTAssertFalse(run.record(pair))
        XCTAssertEqual(run.expected,.darkGray)
    }

    func testOpposedColorCastSuppressesGlobalWhitePointChange() throws {
        var run = ColorSequence()
        for patch in CalibrationPatch.allCases {
            let a = patch.rgb, b = PatchRGB(r:a.r*(patch.isGray ? 1.15 : 0.85), g:a.g, b:a.b)
            XCTAssertTrue(run.record(.init(reference:.init(point:.zero,rgb:a), target:.init(point:.zero,rgb:b), patch:patch)))
        }
        let report = try XCTUnwrap(run.report)
        XCTAssertTrue(report.colorDisagreement); XCTAssertEqual(report.suggestion.color,.identity)
    }

    func testFourActualCodesRecoverKnownOffsetAndScale() throws {
        let ctx = try canvas(950,720)
        ctx.setFillColor(gray:1,alpha:1); ctx.fill(.init(x:0,y:0,width:950,height:720))
        // In top-down camera space, the two left centers are y=190,490; right centers y=150,400.
        let ys = [190,490,150,400]
        for (i,code) in SeamObservation.codes.enumerated() {
            let x = i < 2 ? 300 : 520
            ctx.draw(try XCTUnwrap(GrayCard.qrImage(code)), in:.init(x:x-64,y:720-ys[i]-64,width:128,height:128))
        }
        let reading = try XCTUnwrap(SeamObservation.find(in: XCTUnwrap(ctx.makeImage())))
        XCTAssertEqual(reading.slope,1.2,accuracy:0.02)
        XCTAssertEqual(reading.intercept,0.16,accuracy:0.01)
        let reverse = reading.mapping(targetIsLeft:false)
        XCTAssertEqual(reverse.intercept + reverse.slope*(reading.intercept+reading.slope*0.72),0.72,accuracy:0.001)
        XCTAssertFalse(reading.agrees(with:.init(intercept:0.5,slope:1.2)))
    }

    func testMissingOrDistortedGeometryFails() {
        XCTAssertNil(SeamObservation.fit([:]))
        func corners(_ x: Double, _ y: Double, _ w: Double) -> [CGPoint] {
            [.init(x:x,y:y),.init(x:x+w,y:y),.init(x:x,y:y+w),.init(x:x+w,y:y+w)]
        }
        let photo = ["PSLT":corners(100,80,70), "PSLB":corners(100,360,35),
                     "PSRT":corners(230,65,70),"PSRB":corners(230,350,70)]
        XCTAssertNil(SeamObservation.fit(photo))
    }
}

