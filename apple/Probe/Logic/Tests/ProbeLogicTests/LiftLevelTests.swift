import Foundation
import Testing

@testable import ProbeLogic

@Test func portraitGravity() {
    let rightAndUp = LiftAngles(x: 0.5, y: -0.5, z: sqrt(0.5))
    #expect(abs(rightAndUp.lean - 45) < 0.001)
    #expect(abs(rightAndUp.tilt - 45) < 0.001)
    let leftAndDown = LiftAngles(x: -0.5, y: -0.5, z: -sqrt(0.5))
    #expect(abs(leftAndDown.lean + 45) < 0.001)
    #expect(abs(leftAndDown.tilt + 45) < 0.001)
    #expect(!LiftAngles(x: 0, y: 1, z: 0).level)
}

@Test func greenIncludesBothEdgesAndIgnoresJitter() {
    #expect(LiftAngles(lean: -1, tilt: 5).level)
    #expect(LiftAngles(lean: 1, tilt: -5).level)
    #expect(!LiftAngles(lean: 1.01, tilt: 0).level)
    #expect(!LiftAngles(lean: 0, tilt: -5.01).level)

    var display = LiftLevel(LiftAngles(lean: 1, tilt: 0))
    for _ in 0..<10 {
        display.update(LiftAngles(lean: 1.1, tilt: 0))
        #expect(display.angles.lean <= 1)
        display.update(LiftAngles(lean: 0.9, tilt: 0))
        #expect(display.level)
    }
    for _ in 0..<5 { display.update(LiftAngles(lean: 1.1, tilt: 0)) }
    #expect(!display.level)
    #expect(display.angles.lean < 1.1)
    for _ in 0..<5 { display.update(LiftAngles(lean: 0, tilt: 0)) }
    #expect(display.level)
}

@Test func aBumpCountsEvenIfThePhoneReturns() {
    let start = LiftAngles(lean: -3, tilt: 0)
    var clip = LiftMovement(start)
    clip.measure(LiftAngles(lean: -2, tilt: 0))
    #expect(!clip.rough)
    clip.measure(LiftAngles(lean: -2.2, tilt: -0.8))
    clip.measure(start)
    #expect(clip.rough)
    #expect(abs(clip.largestChange - 1.131) < 0.001)
    #expect(clip.start == start)
}
