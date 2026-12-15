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

    @Test("Sensitivity presets match exact v2.0 Double-Nod and Shake parameters")
    func sensitivityPresetsMatchSpec() {
        #expect(HeadGestureSensitivity.responsive.shakeThreshold == 0.14)
        #expect(HeadGestureSensitivity.responsive.nodThreshold == 0.070)
        #expect(HeadGestureSensitivity.responsive.window == 0.90)
        #expect(HeadGestureSensitivity.responsive.cooldown == 1.00)

        #expect(HeadGestureSensitivity.balanced.shakeThreshold == 0.18)
        #expect(HeadGestureSensitivity.balanced.nodThreshold == 0.095)
        #expect(HeadGestureSensitivity.balanced.window == 0.80)
        #expect(HeadGestureSensitivity.balanced.cooldown == 1.25)

        #expect(HeadGestureSensitivity.deliberate.shakeThreshold == 0.24)
        #expect(HeadGestureSensitivity.deliberate.nodThreshold == 0.130)
        #expect(HeadGestureSensitivity.deliberate.window == 0.75)
        #expect(HeadGestureSensitivity.deliberate.cooldown == 1.45)
    }

    @Test("Double-nod requires downward-first dip, sets nodProgress == 1, triggers .nodYes, and rejects chin-up-first")
    func doubleNodDownwardFirstAndChinUpRejection() {
        let classifier = HeadGestureClassifier(sensitivity: .balanced)
        let t1 = calibrate(classifier)

        let chinUp = runPhases(classifier, startTime: t1, phases: [
            (yaw: 0.0, pitch: 0.20, frames: 4),
            (yaw: 0.0, pitch: 0.0, frames: 4)
        ])
        #expect(chinUp.outputs.compactMap(\.event).isEmpty)
        #expect(chinUp.outputs.allSatisfy { $0.nodProgress == 0 })

        let firstDip = runPhases(classifier, startTime: chinUp.nextTime, phases: [
            (yaw: 0.0, pitch: -0.18, frames: 4),
            (yaw: 0.0, pitch: 0.0, frames: 4)
        ])
        #expect(firstDip.outputs.compactMap(\.event).isEmpty)
        #expect(firstDip.outputs.contains { $0.nodProgress == 1 })

        let secondDip = runPhases(classifier, startTime: firstDip.nextTime, phases: [
            (yaw: 0.0, pitch: -0.18, frames: 4),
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

        let glance = runPhases(classifier, startTime: t1, phases: [
            (yaw: 0.32, pitch: 0.0, frames: 6),
            (yaw: 0.0, pitch: 0.0, frames: 6)
        ])
        #expect(glance.outputs.compactMap(\.event).isEmpty)

        let diagonal = runPhases(classifier, startTime: glance.nextTime, phases: [
            (yaw: 0.30, pitch: 0.30, frames: 5),
            (yaw: -0.30, pitch: -0.30, frames: 5),
            (yaw: 0.0, pitch: 0.0, frames: 5)
        ])
        #expect(diagonal.outputs.compactMap(\.event).isEmpty)

        let tiltedShake = runPhases(classifier, startTime: diagonal.nextTime + 0.90, phases: [
            (yaw: -0.18, pitch: 0.05, frames: 4),
            (yaw: 0.32, pitch: -0.05, frames: 4),
            (yaw: 0.0, pitch: 0.0, frames: 3)
        ])
        #expect(tiltedShake.outputs.compactMap(\.event) == [.shakeNo])
    }

    @Test("Sustained look-away (0.92 rad >= 0.40s) pauses while brief excursion preserves tracking")
    func sustainedLookAwayVsBriefExcursionAndCooldown() {
        let classifier = HeadGestureClassifier(sensitivity: .balanced)
        let t1 = calibrate(classifier)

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

        let firstNod = runPhases(classifier, startTime: briefWide.nextTime + frameStep, phases: [
            (yaw: 0.0, pitch: -0.18, frames: 4),
            (yaw: 0.0, pitch: 0.0, frames: 4),
            (yaw: 0.0, pitch: -0.18, frames: 4),
            (yaw: 0.0, pitch: 0.0, frames: 4)
        ])
        #expect(firstNod.outputs.compactMap(\.event) == [.nodYes])

        let insideCooldown = runPhases(classifier, startTime: firstNod.nextTime, phases: [
            (yaw: 0.0, pitch: -0.20, frames: 4),
            (yaw: 0.0, pitch: 0.0, frames: 4),
            (yaw: 0.0, pitch: -0.20, frames: 4),
            (yaw: 0.0, pitch: 0.0, frames: 4)
        ])
        #expect(insideCooldown.outputs.compactMap(\.event).isEmpty)
        #expect(insideCooldown.outputs.allSatisfy { $0.isCooldown })

        let sustainedLookAway = runPhases(
            classifier,
            startTime: firstNod.nextTime + HeadGestureSensitivity.balanced.cooldown + 0.10,
            phases: [(yaw: 1.05, pitch: 0.0, frames: 15)]
        )
        #expect(sustainedLookAway.outputs.last?.status == .pausedLookingAway)
    }

    @Test("Gesture-gated guided calibration waits indefinitely during .nod/.shake and clamps personal floors")
    func gestureGatedCalibrationWaitsAndClampsFloors() throws {
        let classifier = HeadGestureClassifier(sensitivity: .deliberate)
        classifier.startGuidedCalibration()

        var t: TimeInterval = 0
        var outputs: [HeadGestureClassifierOutput] = []

        // Step 1: Neutral pose for 0.85s
        while t <= 0.85 {
            outputs.append(classifier.process(HeadPoseSample(timestamp: t, yaw: 0.04, pitch: -0.02, confidence: 1.0)))
            t += frameStep
        }

        // Step 2 (.nod): Feeding 4.0s of neutral frames MUST keep calibration in .nod(progress: 0.0) indefinitely
        let idleNodEnd = t + 4.0
        var lastIdleNod: HeadGestureClassifierOutput?
        while t <= idleNodEnd {
            let out = classifier.process(HeadPoseSample(timestamp: t, yaw: 0.04, pitch: -0.02, confidence: 1.0))
            outputs.append(out)
            lastIdleNod = out
            t += frameStep
        }
        #expect(lastIdleNod?.calibrationStep == .nod(progress: 0.0, peakAmplitude: 0.0))

        // 1st gentle dip + rebound -> progress == 0.5
        let firstCalDip = runPhases(classifier, startTime: t, phases: [
            (yaw: 0.04, pitch: -0.02 - 0.080, frames: 5),
            (yaw: 0.04, pitch: -0.02, frames: 5)
        ])
        outputs.append(contentsOf: firstCalDip.outputs)
        t = firstCalDip.nextTime
        if case .nod(let progress, let peak) = firstCalDip.outputs.last?.calibrationStep {
            #expect(progress == 0.5)
            #expect(peak >= 0.050)
        } else {
            Issue.record("Expected .nod(progress: 0.5) after 1st dip")
        }

        // 2nd gentle dip + rebound -> transitions cleanly to .shake(progress: 0.0)
        let secondCalDip = runPhases(classifier, startTime: t, phases: [
            (yaw: 0.04, pitch: -0.02 - 0.080, frames: 5),
            (yaw: 0.04, pitch: -0.02, frames: 5)
        ])
        outputs.append(contentsOf: secondCalDip.outputs)
        t = secondCalDip.nextTime
        #expect(secondCalDip.outputs.contains {
            if case .shake(let progress, _) = $0.calibrationStep { return progress == 0.0 }
            return false
        })

        // Step 3 (.shake): Feeding 4.0s of neutral frames MUST stay in .shake(progress: 0.0) indefinitely
        let idleShakeEnd = t + 4.0
        var lastIdleShake: HeadGestureClassifierOutput?
        while t <= idleShakeEnd {
            let out = classifier.process(HeadPoseSample(timestamp: t, yaw: 0.04, pitch: -0.02, confidence: 1.0))
            outputs.append(out)
            lastIdleShake = out
            t += frameStep
        }
        if case .shake(let progress, _) = lastIdleShake?.calibrationStep {
            #expect(progress == 0.0)
        } else {
            Issue.record("Expected .shake(progress: 0.0) after 4.0s idle")
        }

        // Real two-sided shake + settle
        var completedCal: PersonalHeadCalibration?
        let shakeSchedule: [(yaw: Double, frames: Int)] = [
            (0.04 - 0.12, 6),
            (0.04 + 0.12, 6),
            (0.04, 15)
        ]
        for segment in shakeSchedule where completedCal == nil {
            for _ in 0..<segment.frames {
                let out = classifier.process(
                    HeadPoseSample(timestamp: t, yaw: segment.yaw, pitch: -0.02, confidence: 1.0)
                )
                outputs.append(out)
                t += frameStep
                if case .completed(let cal) = out.calibrationStep {
                    completedCal = cal
                    break
                }
            }
        }
        let savedCal = try #require(completedCal)
        #expect(classifier.customCalibration == savedCal)
        #expect(outputs.compactMap(\.event).isEmpty)
        #expect(outputs.allSatisfy { $0.isCooldown })

        #expect(savedCal.nodThreshold >= 0.065 && savedCal.nodThreshold <= 0.16)
        #expect(savedCal.shakeThreshold >= 0.11 && savedCal.shakeThreshold <= 0.26)
        #expect(classifier.effectiveNodThreshold == savedCal.nodThreshold)
        #expect(classifier.effectiveShakeThreshold == savedCal.shakeThreshold)
        #expect(savedCal.nodThreshold < HeadGestureSensitivity.deliberate.nodThreshold)
        #expect(savedCal.shakeThreshold < HeadGestureSensitivity.deliberate.shakeThreshold)

        // Subtle double-nod below deliberate threshold (0.130) triggers after post-calibration cooldown
        let subtleNod = runPhases(
            classifier,
            startTime: t + HeadGestureSensitivity.deliberate.cooldown + 0.05,
            phases: [
                (yaw: 0.04, pitch: -0.02 - 0.095, frames: 4),
                (yaw: 0.04, pitch: -0.02, frames: 4),
                (yaw: 0.04, pitch: -0.02 - 0.095, frames: 4),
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
        #expect(classifier.effectiveShakeThreshold == HeadGestureSensitivity.deliberate.shakeThreshold)
    }
}
