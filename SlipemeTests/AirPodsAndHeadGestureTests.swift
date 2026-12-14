import Foundation
import Testing
@testable import Slipeme_iOS

@Suite("Slipeme-iOS AirPods & Head Gesture Tests")
struct AirPodsAndHeadGestureTests {

    private let frameStep: TimeInterval = 1.0 / 30.0

    @discardableResult
    private func calibrate(
        _ classifier: HeadGestureClassifier,
        startTime: TimeInterval = 0,
        duration: TimeInterval = 0.45
    ) -> TimeInterval {
        var t = startTime
        let end = startTime + duration
        while t <= end + 1e-9 {
            _ = classifier.process(
                HeadPoseSample(timestamp: t, yaw: 0, pitch: 0, confidence: 1.0, boundingArea: 1.0)
            )
            t += frameStep
        }
        return t
    }

    private func runPhases(
        _ classifier: HeadGestureClassifier,
        startTime: TimeInterval,
        phases: [(yaw: Double, pitch: Double, frames: Int)]
    ) -> (outputs: [HeadGestureClassifierOutput], nextTime: TimeInterval) {
        var t = startTime
        var outputs: [HeadGestureClassifierOutput] = []
        for phase in phases {
            for _ in 0..<phase.frames {
                let output = classifier.process(
                    HeadPoseSample(
                        timestamp: t,
                        yaw: phase.yaw,
                        pitch: phase.pitch,
                        confidence: 1.0,
                        boundingArea: 1.0
                    )
                )
                outputs.append(output)
                t += frameStep
            }
        }
        return (outputs, t)
    }

    @Test("UnifiedHeadPoseService resolves AirPods in .auto when available & connected, falling back to Camera")
    func unifiedHeadPoseServiceResolvesActiveSource() {
        #expect(
            UnifiedHeadPoseService.resolveActiveSource(
                mode: .auto,
                airPodsConnected: true,
                airPodsAvailable: true
            ) == .airPods
        )
        #expect(
            UnifiedHeadPoseService.resolveActiveSource(
                mode: .auto,
                airPodsConnected: false,
                airPodsAvailable: true
            ) == .camera
        )
        #expect(
            UnifiedHeadPoseService.resolveActiveSource(
                mode: .auto,
                airPodsConnected: true,
                airPodsAvailable: false
            ) == .camera
        )
        #expect(
            UnifiedHeadPoseService.resolveActiveSource(
                mode: .airPodsOnly,
                airPodsConnected: false,
                airPodsAvailable: false
            ) == .airPods
        )
        #expect(
            UnifiedHeadPoseService.resolveActiveSource(
                mode: .cameraOnly,
                airPodsConnected: true,
                airPodsAvailable: true
            ) == .camera
        )

        #expect(HandsFreeSourceMode.auto.shortTitle == "Auto")
        #expect(HandsFreeSourceMode.airPodsOnly.shortTitle == "AirPods")
        #expect(HandsFreeSourceMode.cameraOnly.shortTitle == "Camera")
        #expect(ActiveTrackingSource.airPods.symbolName == "airpodspro")
        #expect(ActiveTrackingSource.camera.symbolName == "camera")
    }

    @Test("Crisp pitch nod triggers .nodYes and crisp yaw shake triggers .shakeNo")
    func crispNodAndShakeDetection() {
        let nodClassifier = HeadGestureClassifier(sensitivity: .balanced)
        let t1 = calibrate(nodClassifier)
        let nodResult = runPhases(nodClassifier, startTime: t1, phases: [
            (yaw: 0.0, pitch: -0.28, frames: 5),
            (yaw: 0.0, pitch: 0.28, frames: 5),
            (yaw: 0.0, pitch: 0.0, frames: 3)
        ])
        #expect(nodResult.outputs.compactMap(\.event) == [.nodYes])

        let shakeClassifier = HeadGestureClassifier(sensitivity: .balanced)
        let t2 = calibrate(shakeClassifier)
        let shakeResult = runPhases(shakeClassifier, startTime: t2, phases: [
            (yaw: 0.34, pitch: 0.0, frames: 5),
            (yaw: -0.34, pitch: 0.0, frames: 5),
            (yaw: 0.0, pitch: 0.0, frames: 3)
        ])
        #expect(shakeResult.outputs.compactMap(\.event) == [.shakeNo])
    }

    @Test("Diagonal oscillation and one-way glance do not trigger false gestures")
    func diagonalAndSingleGlanceSuppression() {
        let classifier = HeadGestureClassifier(sensitivity: .balanced)
        let t1 = calibrate(classifier)

        let diagonal = runPhases(classifier, startTime: t1, phases: [
            (yaw: 0.34, pitch: 0.32, frames: 5),
            (yaw: -0.34, pitch: -0.32, frames: 5),
            (yaw: 0.0, pitch: 0.0, frames: 4)
        ])
        #expect(diagonal.outputs.compactMap(\.event).isEmpty)

        let glance = runPhases(classifier, startTime: diagonal.nextTime, phases: [
            (yaw: 0.34, pitch: 0.0, frames: 8),
            (yaw: 0.0, pitch: 0.0, frames: 8)
        ])
        #expect(glance.outputs.compactMap(\.event).isEmpty)
    }

    @Test("Look-away > 0.61 rad pauses and resets buffer; cooldown suppresses double triggers")
    func lookAwayAndCooldownBehavior() {
        let classifier = HeadGestureClassifier(sensitivity: .balanced)
        let t1 = calibrate(classifier)

        let firstNod = runPhases(classifier, startTime: t1, phases: [
            (yaw: 0.0, pitch: -0.28, frames: 5),
            (yaw: 0.0, pitch: 0.28, frames: 5),
            (yaw: 0.0, pitch: 0.0, frames: 2)
        ])
        #expect(firstNod.outputs.compactMap(\.event) == [.nodYes])

        // Immediate second nod inside 1.0s balanced cooldown is suppressed
        let insideCooldown = runPhases(classifier, startTime: firstNod.nextTime, phases: [
            (yaw: 0.0, pitch: -0.30, frames: 5),
            (yaw: 0.0, pitch: 0.30, frames: 5),
            (yaw: 0.0, pitch: 0.0, frames: 3)
        ])
        #expect(insideCooldown.outputs.compactMap(\.event).isEmpty)

        // Turning head > 0.61 rad triggers .pausedLookingAway
        let lookAway = classifier.process(
            HeadPoseSample(timestamp: insideCooldown.nextTime + 1.0, yaw: 0.72, pitch: 0.0, confidence: 1.0)
        )
        #expect(lookAway.event == nil)
        #expect(lookAway.status == .pausedLookingAway)
    }
}
