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
        duration: TimeInterval = 0.45,
        yaw: Double = 0,
        pitch: Double = 0
    ) -> TimeInterval {
        var t = startTime
        let end = startTime + duration
        while t <= end + 1e-9 {
            _ = classifier.process(
                HeadPoseSample(timestamp: t, yaw: yaw, pitch: pitch, confidence: 1.0, boundingArea: 1.0)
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

    @Test("Sensitivity presets match exact Double-Nod and Shake parameters")
    func sensitivityPresetsMatchSpec() {
        #expect(HeadGestureSensitivity.responsive.shakeThreshold == 0.12)
        #expect(HeadGestureSensitivity.responsive.nodThreshold == 0.055)
        #expect(HeadGestureSensitivity.responsive.window == 0.90)
        #expect(HeadGestureSensitivity.responsive.cooldown == 0.95)

        #expect(HeadGestureSensitivity.balanced.shakeThreshold == 0.16)
        #expect(HeadGestureSensitivity.balanced.nodThreshold == 0.075)
        #expect(HeadGestureSensitivity.balanced.window == 0.80)
        #expect(HeadGestureSensitivity.balanced.cooldown == 1.15)

        #expect(HeadGestureSensitivity.deliberate.shakeThreshold == 0.21)
        #expect(HeadGestureSensitivity.deliberate.nodThreshold == 0.105)
        #expect(HeadGestureSensitivity.deliberate.window == 0.75)
        #expect(HeadGestureSensitivity.deliberate.cooldown == 1.35)
    }

    @Test("Double-nod requires downward-first dip, sets nodProgress == 1, triggers .nodYes, and rejects chin-up-first")
    func doubleNodDownwardFirstAndChinUpRejection() {
        let classifier = HeadGestureClassifier(sensitivity: .balanced)
        let t1 = calibrate(classifier)

        // Chin-up first (+pitch) does not start a nod
        let chinUp = runPhases(classifier, startTime: t1, phases: [
            (yaw: 0.0, pitch: 0.18, frames: 4),
            (yaw: 0.0, pitch: 0.0, frames: 4)
        ])
        #expect(chinUp.outputs.compactMap(\.event).isEmpty)
        #expect(chinUp.outputs.allSatisfy { $0.nodProgress == 0 })

        // First downward dip + rebound advances nodProgress == 1 without triggering
        let firstDip = runPhases(classifier, startTime: chinUp.nextTime, phases: [
            (yaw: 0.0, pitch: -0.16, frames: 4),
            (yaw: 0.0, pitch: 0.0, frames: 4)
        ])
        #expect(firstDip.outputs.compactMap(\.event).isEmpty)
        #expect(firstDip.outputs.contains { $0.nodProgress == 1 })

        // Second downward dip + rebound triggers .nodYes
        let secondDip = runPhases(classifier, startTime: firstDip.nextTime, phases: [
            (yaw: 0.0, pitch: -0.16, frames: 4),
            (yaw: 0.0, pitch: 0.0, frames: 4)
        ])
        let nodOutputs = secondDip.outputs.filter { $0.event == .nodYes }
        #expect(nodOutputs.count == 1)
        #expect(nodOutputs.first?.nodProgress == 2)
        #expect(nodOutputs.first?.isCooldown == true)
    }

    @Test("Off-center & tilted shake triggers .shakeNo while glance and diagonal motion are rejected")
    func offCenterTiltedShakeAndRejections() {
        let classifier = HeadGestureClassifier(sensitivity: .balanced)
        let t1 = calibrate(classifier)

        // One-way glance without negative excursion -> nil
        let glance = runPhases(classifier, startTime: t1, phases: [
            (yaw: 0.30, pitch: 0.0, frames: 6),
            (yaw: 0.0, pitch: 0.0, frames: 6)
        ])
        #expect(glance.outputs.compactMap(\.event).isEmpty)

        // Equal-amplitude diagonal oscillation -> rejected
        let diagonal = runPhases(classifier, startTime: glance.nextTime, phases: [
            (yaw: 0.28, pitch: 0.28, frames: 5),
            (yaw: -0.28, pitch: -0.28, frames: 5),
            (yaw: 0.0, pitch: 0.0, frames: 5)
        ])
        #expect(diagonal.outputs.compactMap(\.event).isEmpty)

        // Off-center shake with mild vertical tilt (pitchSpan < yawSpan * 0.90) -> .shakeNo
        let tiltedShake = runPhases(classifier, startTime: diagonal.nextTime + 0.90, phases: [
            (yaw: -0.16, pitch: 0.05, frames: 4),
            (yaw: 0.28, pitch: -0.05, frames: 4),
            (yaw: 0.0, pitch: 0.0, frames: 3)
        ])
        #expect(tiltedShake.outputs.compactMap(\.event) == [.shakeNo])
    }

    @Test("Sustained look-away (0.92 rad >= 0.40s) pauses while brief excursion preserves tracking")
    func sustainedLookAwayVsBriefExcursionAndCooldown() {
        let classifier = HeadGestureClassifier(sensitivity: .balanced)
        let t1 = calibrate(classifier)

        // Brief wide excursion (< 0.40s) does not reset tracking
        let briefWide = runPhases(classifier, startTime: t1, phases: [
            (yaw: 1.02, pitch: 0.0, frames: 6)
        ])
        #expect(briefWide.outputs.allSatisfy { $0.status != .pausedLookingAway })

        let resumed = classifier.process(
            HeadPoseSample(timestamp: briefWide.nextTime, yaw: 0.0, pitch: 0.0, confidence: 1.0)
        )
        if case .tracking = resumed.status {
            // Expected
        } else {
            Issue.record("Expected brief wide yaw < 0.40s to remain in tracking state")
        }

        // Trigger double-nod and verify 1.15s cooldown suppresses immediate repeat
        let firstNod = runPhases(classifier, startTime: briefWide.nextTime + frameStep, phases: [
            (yaw: 0.0, pitch: -0.16, frames: 4),
            (yaw: 0.0, pitch: 0.0, frames: 4),
            (yaw: 0.0, pitch: -0.16, frames: 4),
            (yaw: 0.0, pitch: 0.0, frames: 4)
        ])
        #expect(firstNod.outputs.compactMap(\.event) == [.nodYes])

        let insideCooldown = runPhases(classifier, startTime: firstNod.nextTime, phases: [
            (yaw: 0.0, pitch: -0.18, frames: 4),
            (yaw: 0.0, pitch: 0.0, frames: 4),
            (yaw: 0.0, pitch: -0.18, frames: 4),
            (yaw: 0.0, pitch: 0.0, frames: 4)
        ])
        #expect(insideCooldown.outputs.compactMap(\.event).isEmpty)
        #expect(insideCooldown.outputs.allSatisfy { $0.isCooldown })

        // Sustained look-away (> 0.92 rad held >= 0.40s) enters .pausedLookingAway
        let sustainedLookAway = runPhases(
            classifier,
            startTime: firstNod.nextTime + HeadGestureSensitivity.balanced.cooldown + 0.10,
            phases: [(yaw: 1.05, pitch: 0.0, frames: 15)]
        )
        #expect(sustainedLookAway.outputs.last?.status == .pausedLookingAway)
    }

    @Test("3-step guided calibration overrides defaults and suppresses swipes during calibration")
    func guidedCalibrationFlowAndCustomThresholds() throws {
        let classifier = HeadGestureClassifier(sensitivity: .deliberate)
        classifier.startGuidedCalibration()

        var t: TimeInterval = 0
        var outputs: [HeadGestureClassifierOutput] = []

        // Step 1: Neutral pose for 0.85s
        while t <= 0.85 {
            outputs.append(classifier.process(HeadPoseSample(timestamp: t, yaw: 0.04, pitch: -0.02, confidence: 1.0)))
            t += frameStep
        }

        // Step 2: Nod dip for 1.65s
        var sawNodStep = false
        let nodEnd = t + 1.65
        var nodFrame = 0
        while t <= nodEnd {
            let pitchDelta: Double = (nodFrame >= 5 && nodFrame < 14) ? -0.075 : 0.0
            let out = classifier.process(HeadPoseSample(timestamp: t, yaw: 0.04, pitch: -0.02 + pitchDelta, confidence: 1.0))
            outputs.append(out)
            if case .nod = out.calibrationStep { sawNodStep = true }
            nodFrame += 1
            t += frameStep
        }
        #expect(sawNodStep)

        // Step 3: Shake span for 1.65s+
        var sawShakeStep = false
        var completedCal: PersonalHeadCalibration?
        let shakeEnd = t + 1.75
        var shakeFrame = 0
        while t <= shakeEnd {
            let yawDelta: Double
            if shakeFrame >= 5 && shakeFrame < 14 {
                yawDelta = -0.15
            } else if shakeFrame >= 16 && shakeFrame < 25 {
                yawDelta = 0.15
            } else {
                yawDelta = 0.0
            }
            let out = classifier.process(HeadPoseSample(timestamp: t, yaw: 0.04 + yawDelta, pitch: -0.02, confidence: 1.0))
            outputs.append(out)
            if case .shake = out.calibrationStep { sawShakeStep = true }
            if case .completed(let cal) = out.calibrationStep {
                completedCal = cal
                t += frameStep
                break
            }
            shakeFrame += 1
            t += frameStep
        }
        #expect(sawShakeStep)
        let savedCal = try #require(completedCal)
        #expect(classifier.customCalibration == savedCal)
        #expect(outputs.compactMap(\.event).isEmpty)
        #expect(outputs.allSatisfy { $0.isCooldown })

        #expect(classifier.effectiveNodThreshold == savedCal.nodThreshold)
        #expect(savedCal.nodThreshold < HeadGestureSensitivity.deliberate.nodThreshold)
        #expect(classifier.effectiveShakeThreshold == savedCal.shakeThreshold)
        #expect(savedCal.shakeThreshold < HeadGestureSensitivity.deliberate.shakeThreshold)

        // Subtle double-nod below deliberate threshold now triggers .nodYes (after post-calibration cooldown)
        let subtleNod = runPhases(
            classifier,
            startTime: t + HeadGestureSensitivity.deliberate.cooldown + 0.05,
            phases: [
                (yaw: 0.04, pitch: -0.02 - 0.070, frames: 4),
                (yaw: 0.04, pitch: -0.02, frames: 4),
                (yaw: 0.04, pitch: -0.02 - 0.070, frames: 4),
                (yaw: 0.04, pitch: -0.02, frames: 4)
            ]
        )
        #expect(subtleNod.outputs.compactMap(\.event) == [.nodYes])

        // Cancel preserves saved calibration; reset clears it
        classifier.startGuidedCalibration()
        classifier.cancelGuidedCalibration()
        #expect(classifier.customCalibration == savedCal)

        classifier.resetCalibration()
        #expect(classifier.customCalibration == nil)
        #expect(classifier.effectiveNodThreshold == HeadGestureSensitivity.deliberate.nodThreshold)
    }
}
