import XCTest
import AppKit
@testable import PixelDial

final class ProfileTests:XCTestCase {
    private func samples(_ page:ProfilePage, yellow:Double=0.0, magenta:Double=0.0,
                         gray:Double=0.0, grayLevel:Double=1.0) -> ProfileSamples {
        .init(page:page,pairs:page.colors.map { swatch in
            let x=swatch.rgb
            let change=swatch.group == .yellow ? yellow : swatch.group == .magenta ? magenta : gray
            let factor=swatch.group == .gray ? grayLevel : 1
            let ref=PatchRGB(r:x.x,g:x.y,b:x.z)
            let target=PatchRGB(r:x.x*exp(change)*factor,g:x.y*exp(-0.32*change)*factor,b:x.z*factor)
            return CardPair(reference:.init(point:.zero,rgb:ref),target:.init(point:.zero,rgb:target))
        })
    }

    func testICCTransformProtectsMagentaGraysAndLuminance() throws {
        let space=try XCTUnwrap(CGColorSpace(name:CGColorSpace.adobeRGB1998))
        let profile=try YellowICC(try XCTUnwrap(space.copyICCData()) as Data)
        let training=samples(.training,yellow:0.06)
        let nodes=try profile.nodes(from:training)
        let bytes=profile.make(nodes:nodes,name:"PixelDial test")
        try profile.check(bytes)
        let generated=try XCTUnwrap(CGColorSpace(iccData:bytes as CFData))
        for x:[CGFloat] in [[0.72,0.69,0.34,1],[0.77,0.72,0.51,1],[0.41,0.41,0.41,1],[0.74,0.38,0.72,1]] {
            let original=try XCTUnwrap(CGColor(colorSpace:space,components:x))
            let result=try XCTUnwrap(original.converted(to:generated,intent:.relativeColorimetric,options:nil))
            let returned=try XCTUnwrap(result.converted(to:space,intent:.relativeColorimetric,options:nil)?.components)
            for ch in 0..<3 {XCTAssertEqual(x[ch],returned[ch],accuracy:0.012)}
        }
    }

    func testValidationUsesOnlyHeldOutSwatchesAndBothLayouts() {
        XCTAssertTrue(Set(ProfileSwatch.training.map(\.rgb)).isDisjoint(with:Set(ProfileSwatch.validation.map(\.rgb))))
        let a=samples(.baseline,yellow:0.04),b=samples(.repeatBaseline,yellow:0.04)
        let improved=samples(.candidate,yellow:0.01),repeatOK=samples(.repeatCandidate,yellow:0.01)
        XCTAssertTrue(ProfileValidation.evaluate(a,b,improved,repeatOK).accepted)
        XCTAssertFalse(ProfileValidation.evaluate(a,b,improved,b).accepted)
        for bad in [samples(.repeatCandidate,magenta:0.025),samples(.repeatCandidate,gray:0.03),samples(.repeatCandidate,grayLevel:0.87)] {
            XCTAssertFalse(ProfileValidation.evaluate(a,b,improved,bad).accepted)
        }
    }

    func testRegisteredSamplingFollowsZoomAndIgnoresTranslationAndRoll() throws {
        let canvas=try XCTUnwrap(CGContext(data:nil,width:1000,height:1000,bitsPerComponent:8,bytesPerRow:4000,
            space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue))
        let image=try XCTUnwrap(canvas.makeImage())
        func plane(scale:Double,shift:Double,angle:Double) throws -> MarkerPlane {
            func position(_ x:Double,_ y:Double) -> CGPoint {
                .init(x:0.1+shift+scale*(x*cos(angle)-y*sin(angle)),y:0.45+scale*(x*sin(angle)+y*cos(angle)))
            }
            return try MarkerPlane(position(0,1),position(4.6,1),position(4.6,0),position(0,0),units:4.6,image:image)
        }
        let p=try plane(scale:0.10,shift:0,angle:0),q=try plane(scale:0.055,shift:0.45,angle:0.12)
        let (first,large)=try p.region(x:1.475,y:0.5,half:0.19)
        let (last,small)=try q.region(x:1.475,y:0.5,half:0.19)
        let rgb=PatchRGB(r:0.4,g:0.5,b:0.6)
        XCTAssertGreaterThan(hypot(first.x-last.x,first.y-last.y),0.3)
        XCTAssertGreaterThan(large,small)
        XCTAssertTrue(CardReading(point:first,rgb:rgb,shape:p.shape).sameView(as:.init(point:last,rgb:rgb,shape:q.shape)))
        XCTAssertThrowsError(try plane(scale:0.012,shift:0,angle:0))
    }

    func testChartsRecognizeEveryTileInEachPosition() throws {
        let w=1850,h=420
        let ctx=try XCTUnwrap(CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue))
        ctx.interpolationQuality = .none
        for page in ProfilePage.allCases {
            ctx.setFillColor(gray:0.48,alpha:1);ctx.fill(.init(x:0,y:0,width:w,height:h))
            ctx.saveGState()
            if page == .repeatCandidate || page == .repeatBaseline {
                ctx.translateBy(x:260,y:28);ctx.rotate(by:0.04);ctx.scaleBy(x:0.72,y:0.72)
            }
            for target in [false,true] {
                let x=target ? 975.0 : 50.0,s=167.0,y=130.0
                for i in 0..<12 {
                    let color=page.colors[page.index(at:i)].rgb
                    let cx=x+(1.475+Double(i%4)*0.55)*s, cy=y+(1.05-Double(i/4)*0.55)*s
                    ctx.setFillColor(red:color.x,green:color.y,blue:color.z,alpha:1)
                    ctx.fill(.init(x:cx-0.255*s,y:cy-0.255*s,width:0.51*s,height:0.51*s))
                }
                for right in [false,true] {
                    let xx=x+(right ? 3.6*s : 0)
                    ctx.setFillColor(gray:1,alpha:1);ctx.fill(.init(x:xx-18,y:y-18,width:s+36,height:s+36))
                    ctx.draw(try XCTUnwrap(GrayCard.qrImage(page.code(target,right))),in:.init(x:xx,y:y,width:s,height:s))
                }
            }
            ctx.restoreGState()
            let (read,hint)=ProfileSamples.scan(try XCTUnwrap(ctx.makeImage()))
            let sample=try XCTUnwrap(read,hint)
            XCTAssertEqual(sample.page,page)
            for (i,pair) in sample.pairs.enumerated() {
                XCTAssertEqual(pair.target.rgb.r,page.colors[i].rgb.x,accuracy:0.015)
                XCTAssertEqual(pair.reference.rgb.b,page.colors[i].rgb.z,accuracy:0.015)
            }
        }
    }
}
