import XCTest
import CoreGraphics
@testable import PixelDial

final class MeasurementTests: XCTestCase {
    func testSameFrameIdentifiesBothDistinctGrayCards() throws {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let c = try XCTUnwrap(CGContext(data: nil, width: 1000, height: 420, bitsPerComponent: 8,
                                      bytesPerRow: 4000, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        c.interpolationQuality = .none
        for target in [false,true] {
            let x = target ? 500 : 0
            c.setFillColor(red: target ? 0.64 : 0.62, green: target ? 0.55 : 0.62, blue: target ? 0.48 : 0.62, alpha: 1)
            c.fill(CGRect(x: x, y: 0, width: 500, height: 420))
            c.setFillColor(gray: 1, alpha: 1); c.fill(CGRect(x: x+40, y: 120, width: 180, height: 180))
            let qr = try XCTUnwrap(GrayCard.code(target))
            c.draw(qr, in: CGRect(x: x+55, y: 135, width: 150, height: 150))
        }
        let pair = try XCTUnwrap(CardPair.find(in: XCTUnwrap(c.makeImage())))
        let suggestion = CameraSuggestion(reference: pair.reference.rgb, target: pair.target.rgb)
        XCTAssertLessThan(suggestion.relativeLight, 1)
        XCTAssertLessThan(suggestion.color.r, suggestion.color.b)
        XCTAssertLessThan(pair.reference.point.x, pair.target.point.x)
    }

    func testSameSamplesGiveNoCorrection() {
        let gray = PatchRGB(r: 0.62, g: 0.62, b: 0.62)
        let s = CameraSuggestion(reference: gray, target: gray)
        XCTAssertEqual(s.color, .identity)
    }

}
