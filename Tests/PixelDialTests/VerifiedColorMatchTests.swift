import XCTest
@testable import PixelDial

final class VerifiedColorMatchTests: XCTestCase {
    /// Synthetic same-frame pairs. Bias is applied in linear light; luminance
    /// alone may differ by an arbitrary factor independently for each patch.
    private func sweep(exposure: Double = 1, offset: CGFloat = 0,
                       _ bias: (CalibrationPatch) -> Double) -> SequenceReport {
        var run = ColorSequence()
        for patch in CalibrationPatch.allCases {
            let a = patch.rgb, linear = a.linearChannels
            func encode(_ x: Double) -> Double { x <= 0.0031308 ? 12.92*x : 1.055*pow(x,1/2.4)-0.055 }
            let red = linear[0]*(1+bias(patch))
            let scale = exposure*a.luminance/(0.2126*red+0.7152*linear[1]+0.0722*linear[2])
            let b = PatchRGB(r:encode(red*scale),g:encode(linear[1]*scale),b:encode(linear[2]*scale))
            let point = CGPoint(x:0.3+offset,y:0.5)
            _ = run.record(.init(reference:.init(point:point,rgb:a), target:.init(point:point,rgb:b),patch:patch))
        }
        return run.report!
    }

    func testBrightnessAloneDoesNotProposeAnyTrial() {
        let run = VerifiedColorMatch(initial:.identity,stage:{ _ in XCTFail(); return false },resolve:{ _ in XCTFail(); return false })
        let baseline = sweep(exposure:0.54) { _ in 0 }
        XCTAssertLessThan(baseline.meanError,1e-8)
        XCTAssertTrue(run.consume(baseline))
        XCTAssertFalse(run.consume(baseline))
        XCTAssertEqual(run.attempts,0)
    }

    func testVerifiesBeforeCommittingAndStopsAtConvergence() {
        var decisions = [Bool]()
        let run = VerifiedColorMatch(initial:.identity,stage:{ _ in true },resolve:{ decisions.append($0); return true })
        let baseline = sweep { _ in 0.24 }, improved = sweep { _ in 0 }
        XCTAssertTrue(run.consume(baseline)); XCTAssertTrue(run.consume(baseline))
        XCTAssertTrue(decisions.isEmpty)
        XCTAssertFalse(run.consume(improved))
        XCTAssertEqual(decisions,[true]); XCTAssertEqual(run.kept,1)
        XCTAssertEqual(run.best?.meanError,improved.meanError)
    }

    func testYellowTrialRejectsSpillIntoOneGoodColorEvenIfAverageImproves() {
        var decision = [Bool](), candidates = [ColorGains]()
        let run = VerifiedColorMatch(initial:.identity,stage:{ candidates.append($0); return true },resolve:{ decision.append($0); return true })
        let yellow = sweep { $0 == .yellow ? 0.55 : 0 }
        XCTAssertTrue(run.consume(yellow)); XCTAssertTrue(run.consume(yellow))
        XCTAssertNotNil(candidates.first?.tones)
        let spill = sweep { $0 == .blue ? 0.21 : 0 }
        XCTAssertGreaterThan(yellow.meanError-spill.meanError,run.threshold)
        XCTAssertFalse(run.consume(spill))
        XCTAssertEqual(decision,[false]); XCTAssertEqual(run.best?.meanError,yellow.meanError)
    }

    func testImprovementBelowMeasuredNoiseIsRejected() {
        var decisions = [Bool]()
        let run = VerifiedColorMatch(initial:.identity,stage:{ _ in true },resolve:{ decisions.append($0); return true })
        XCTAssertTrue(run.consume(sweep { _ in 0.27 }))
        XCTAssertTrue(run.consume(sweep { _ in 0.30 }))
        XCTAssertGreaterThan(run.threshold,0.16)
        _ = run.consume(sweep { _ in 0.295 })
        XCTAssertEqual(decisions,[false]); XCTAssertEqual(run.kept,0)
        run.cancel()
    }

    func testCancelOrMovedCameraRollsBackOnlyTheUnverifiedTrial() {
        for move in [true,false] {
            var decisions = [Bool]()
            let run = VerifiedColorMatch(initial:.identity,stage:{ _ in true },resolve:{ decisions.append($0); return true })
            let before = sweep { _ in 0.34 }
            XCTAssertTrue(run.consume(before)); XCTAssertTrue(run.consume(before))
            XCTAssertTrue(run.consume(sweep { _ in 0.12 }))
            if move { XCTAssertFalse(run.consume(sweep(offset:0.12) { _ in 0 })) }
            run.cancel(); run.cancel()
            XCTAssertEqual(decisions,[true,false]); XCTAssertEqual(run.kept,1)
        }
    }

    func testBetterColorWithReducedGrayBrightnessIsRejected() {
        var decisions = [Bool]()
        let run = VerifiedColorMatch(initial:.identity,stage:{ _ in true },resolve:{ decisions.append($0); return true })
        let original = sweep { _ in 0.21 }
        XCTAssertTrue(run.consume(original)); XCTAssertTrue(run.consume(original))
        _ = run.consume(sweep(exposure:0.83) { _ in 0.01 })
        XCTAssertEqual(decisions,[false]); XCTAssertEqual(run.kept,0)
        XCTAssertTrue(run.lastDecision?.contains(L("已撤回，灰阶亮度变化超出容差。")) == true)
        run.cancel()
    }

    func testThreeTrialsIsAHardLimit() {
        var decisions = [Bool]()
        let run = VerifiedColorMatch(initial:.identity,stage:{ _ in true },resolve:{ decisions.append($0); return true })
        let before = sweep { _ in 0.55 }
        XCTAssertTrue(run.consume(before)); XCTAssertTrue(run.consume(before))
        XCTAssertTrue(run.consume(sweep { _ in 0.39 })); XCTAssertTrue(run.consume(sweep { _ in 0.23 }))
        XCTAssertFalse(run.consume(sweep { _ in 0.08 }))
        XCTAssertEqual(decisions,[true,true,true]); XCTAssertEqual(run.attempts,3)
    }

    func testLegacyGainsPreserveMonotoneLocalEditsAndBothEndpoints() throws {
        let old = try JSONDecoder().decode(ColorGains.self,from:Data(#"{"r":1,"g":1,"b":1}"#.utf8))
        XCTAssertEqual(old,.identity)
        var next = old
        let readings = sweep { $0 == .yellow ? 0.48 : 0 }
        next.tones = ChannelTones().fitted(to:readings,focus:.yellow)
        let ramp = (0...1023).map { Float($0)/1023 }
        let table = next.transform(.init(red:ramp,green:ramp,blue:ramp))
        XCTAssertNotEqual(table.red,ramp)
        for channel in [table.red,table.green,table.blue] {
            XCTAssertEqual(channel.first,0); XCTAssertEqual(channel.last,1)
            XCTAssertTrue(zip(channel,channel.dropFirst()).allSatisfy { $0 <= $1 })
        }
        XCTAssertEqual(next.adding(.identity),next)
        XCTAssertEqual(try JSONDecoder().decode(ColorGains.self,from:JSONEncoder().encode(next)),next)
    }
}
