import CoreGraphics
import Foundation

/// Preferred input source for Hands-Free head-gesture tracking.
public enum HandsFreeSourceMode: String, CaseIterable, Identifiable, Sendable {
    case auto
    case airPodsOnly
    case cameraOnly

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .auto:
            return "Auto (AirPods → Camera)"
        case .airPodsOnly:
            return "AirPods Only"
        case .cameraOnly:
            return "Camera Only"
        }
    }

    public var shortTitle: String {
        switch self {
        case .auto:
            return "Auto"
        case .airPodsOnly:
            return "AirPods"
        case .cameraOnly:
            return "Camera"
        }
    }

    public var symbolName: String {
        switch self {
        case .auto:
            return "airpodspro"
        case .airPodsOnly:
            return "airpodspro"
        case .cameraOnly:
            return "camera"
        }
    }
}

/// Active sensor pipeline currently driving `UnifiedHeadPoseService`.
public enum ActiveTrackingSource: String, Sendable, Equatable {
    case none
    case airPods
    case camera

    public var label: String {
        switch self {
        case .none:
            return "Off"
        case .airPods:
            return "AirPods"
        case .camera:
            return "Camera"
        }
    }

    public var symbolName: String {
        switch self {
        case .none:
            return "circle.slash"
        case .airPods:
            return "airpodspro"
        case .camera:
            return "camera"
        }
    }
}

/// Single face-pose or AirPods attitude measurement fed into `HeadGestureClassifier`.
public struct HeadPoseSample: Sendable, Equatable {
    public let timestamp: TimeInterval
    public let yaw: Double
    public let pitch: Double
    public let confidence: Float
    public let boundingArea: Double

    public init(
        timestamp: TimeInterval,
        yaw: Double,
        pitch: Double,
        confidence: Float,
        boundingArea: Double = 0.25
    ) {
        self.timestamp = timestamp
        self.yaw = yaw
        self.pitch = pitch
        self.confidence = confidence
        self.boundingArea = boundingArea
    }
}

/// Recognized intentional head gestures.
public enum HeadGestureEvent: String, Sendable, Equatable {
    case nodYes
    case shakeNo
}

/// Sensitivity presets tuning angle thresholds, sliding windows, and cooldown durations.
public enum HeadGestureSensitivity: String, CaseIterable, Identifiable, Sendable {
    case responsive
    case balanced
    case deliberate

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .responsive:
            return "Responsive"
        case .balanced:
            return "Balanced"
        case .deliberate:
            return "Deliberate"
        }
    }

    public var shakeThreshold: Double {
        switch self {
        case .responsive:
            return 0.14
        case .balanced:
            return 0.18
        case .deliberate:
            return 0.24
        }
    }

    public var nodThreshold: Double {
        switch self {
        case .responsive:
            return 0.070
        case .balanced:
            return 0.095
        case .deliberate:
            return 0.130
        }
    }

    public var window: TimeInterval {
        switch self {
        case .responsive:
            return 0.90
        case .balanced:
            return 0.80
        case .deliberate:
            return 0.75
        }
    }

    public var nodSequenceWindow: TimeInterval {
        switch self {
        case .responsive:
            return 1.45
        case .balanced:
            return 1.30
        case .deliberate:
            return 1.15
        }
    }

    public var cooldown: TimeInterval {
        switch self {
        case .responsive:
            return 1.00
        case .balanced:
            return 1.25
        case .deliberate:
            return 1.45
        }
    }
}

/// Live tracking state emitted by `HeadGestureClassifier` and `UnifiedHeadPoseService`.
public enum HeadPoseStatus: Equatable, Sendable {
    case inactive
    case calibrating
    case tracking(dx: Double, dy: Double)
    case noFace
    case pausedLookingAway
    case permissionDenied
    case cameraUnavailable
}

/// Normalized face-mapping overlay geometry in SwiftUI top-left coordinates (`0...1`) for live preview rendering.
public struct FaceMappingSnapshot: Equatable, Sendable {
    public let faceBox: CGRect
    public let leftEye: CGPoint
    public let rightEye: CGPoint
    public let noseTip: CGPoint
    public let dyaw: Double
    public let dpitch: Double
    public let nodProgress: Int

    public init(
        faceBox: CGRect,
        leftEye: CGPoint,
        rightEye: CGPoint,
        noseTip: CGPoint,
        dyaw: Double,
        dpitch: Double,
        nodProgress: Int
    ) {
        self.faceBox = faceBox
        self.leftEye = leftEye
        self.rightEye = rightEye
        self.noseTip = noseTip
        self.dyaw = dyaw
        self.dpitch = dpitch
        self.nodProgress = nodProgress
    }
}

/// Persisted user-specific gesture amplitude thresholds captured via guided 3-step calibration.
public struct PersonalHeadCalibration: Codable, Equatable, Sendable {
    public let nodThreshold: Double
    public let shakeThreshold: Double
    public let calibratedAt: Date

    public init(nodThreshold: Double, shakeThreshold: Double, calibratedAt: Date = .now) {
        self.nodThreshold = nodThreshold
        self.shakeThreshold = shakeThreshold
        self.calibratedAt = calibratedAt
    }
}

/// Active step of the guided 3-step head gesture calibration flow.
public enum HeadCalibrationStep: Equatable, Sendable {
    case idle
    case neutral(progress: Double)
    case nod(progress: Double, peakAmplitude: Double)
    case shake(progress: Double, peakSpan: Double)
    case completed(PersonalHeadCalibration)
}

/// Output produced by processing a sample frame through `HeadGestureClassifier`.
public struct HeadGestureClassifierOutput: Equatable, Sendable {
    public let event: HeadGestureEvent?
    public let status: HeadPoseStatus
    public let dyaw: Double
    public let dpitch: Double
    public let nodProgress: Int
    public let isCooldown: Bool
    public let calibrationStep: HeadCalibrationStep

    public init(
        event: HeadGestureEvent?,
        status: HeadPoseStatus,
        dyaw: Double,
        dpitch: Double,
        nodProgress: Int = 0,
        isCooldown: Bool = false,
        calibrationStep: HeadCalibrationStep = .idle
    ) {
        self.event = event
        self.status = status
        self.dyaw = dyaw
        self.dpitch = dpitch
        self.nodProgress = nodProgress
        self.isCooldown = isCooldown
        self.calibrationStep = calibrationStep
    }
}

/// Pure signal-processing state machine that detects crisp double-nods, tilt-tolerant shakes, and guided calibration.
public final class HeadGestureClassifier {
    public static let minimumConfidence: Float = 0.70
    public static let noFaceTimeout: TimeInterval = 0.50
    public static let lookAwayYawLimit: Double = 0.92
    public static let lookAwayHoldDuration: TimeInterval = 0.40
    public static let calibrationDuration: TimeInterval = 0.40
    public static let guidedNeutralDuration: TimeInterval = 0.80
    public static let guidedNodDipEntryThreshold: Double = 0.050
    public static let guidedNodMaxHoldDuration: TimeInterval = 0.90
    public static let guidedShakeSideExcursion: Double = 0.08
    public static let guidedShakeMinSpan: Double = 0.18
    public static let guidedShakeSettleDuration: TimeInterval = 0.25
    public static let guidedShakeSettleTolerance: Double = 0.07
    public static let idleAdaptationThreshold: Double = 0.032
    public static let idleBaselineAlpha: Double = 0.02
    public static let emaAlpha: Double = 0.48
    public static let axisIsolationRatio: Double = 0.65
    public static let nodAxisIsolationRatio: Double = 0.82
    public static let maxSingleDipDuration: TimeInterval = 0.75

    private struct BufferedSample {
        let timestamp: TimeInterval
        let dyaw: Double
        let dpitch: Double
    }

    private enum NodPhase: Equatable {
        case neutral
        case firstDip(sign: Double, peakExcursion: Double, startTime: TimeInterval)
        case awaitingSecondDip(sign: Double, completedAt: TimeInterval, anchorPitch: Double)
        case secondDip(sign: Double, firstCompletedAt: TimeInterval, anchorPitch: Double, peakExcursion: Double, startTime: TimeInterval)
    }

    private enum GuidedPhase: Equatable {
        case idle
        case neutral(startTime: TimeInterval?)
        case nod(dipsCompleted: Int, inDip: Bool, needsNeutralReset: Bool, currentDipPeak: Double, maxDipPeak: Double, dipStartTime: TimeInterval?)
        case shake(nodPeak: Double, anchorYaw: Double, minYaw: Double, maxYaw: Double, peakSpan: Double, reversalDetectedAt: TimeInterval?)
    }

    public var sensitivity: HeadGestureSensitivity
    public var customCalibration: PersonalHeadCalibration?

    public var effectiveNodThreshold: Double {
        customCalibration?.nodThreshold ?? sensitivity.nodThreshold
    }

    public var effectiveShakeThreshold: Double {
        customCalibration?.shakeThreshold ?? sensitivity.shakeThreshold
    }

    private var lastValidTimestamp: TimeInterval?
    private var firstMissingFaceTimestamp: TimeInterval?
    private var calibrationStartTimestamp: TimeInterval?
    private var calibrationYaws: [Double] = []
    private var calibrationPitches: [Double] = []
    private var baselineYaw: Double?
    private var baselinePitch: Double?
    private var smoothedDyaw: Double = 0
    private var smoothedDpitch: Double = 0
    private var hasSmoothedSample: Bool = false
    private var ringBuffer: [BufferedSample] = []
    private var nodPhase: NodPhase = .neutral
    private var lookAwayStartTimestamp: TimeInterval?
    private var cooldownUntil: TimeInterval?
    private var isPausedLookingAway: Bool = false
    private var inNoFaceState: Bool = false
    private var guidedPhase: GuidedPhase = .idle

    public init(
        sensitivity: HeadGestureSensitivity = .balanced,
        customCalibration: PersonalHeadCalibration? = nil
    ) {
        self.sensitivity = sensitivity
        self.customCalibration = customCalibration
    }

    /// Selects the largest foreground face by normalized bounding area.
    public static func selectPrimaryFace(from samples: [HeadPoseSample]) -> HeadPoseSample? {
        samples
            .filter { $0.boundingArea > 0 && $0.yaw.isFinite && $0.pitch.isFinite }
            .max { $0.boundingArea < $1.boundingArea }
    }

    /// Resets calibration, baselines, smoothing, and oscillation buffers while preserving `customCalibration`.
    public func reset() {
        guidedPhase = .idle
        resetTransientState()
    }

    /// Recenter neutral pose and clear motion buffers while keeping any active `customCalibration`.
    public func recenter() {
        resetTransientState()
    }

    /// Clears any personalized calibration thresholds, reverting to the selected `sensitivity` preset.
    public func resetCalibration() {
        customCalibration = nil
        guidedPhase = .idle
        resetTransientState()
    }

    /// Begins guided 3-step calibration (`neutral` -> `nod` -> `shake`) without triggering swipes.
    public func startGuidedCalibration() {
        resetTransientState()
        guidedPhase = .neutral(startTime: nil)
    }

    /// Cancels an active guided calibration flow and returns to `.idle` without modifying `customCalibration`.
    public func cancelGuidedCalibration() {
        guidedPhase = .idle
        ringBuffer.removeAll(keepingCapacity: false)
        nodPhase = .neutral
        cooldownUntil = nil
    }

    /// Processes a list of detected face samples at `timestamp`, selecting only the largest foreground face.
    public func process(samples: [HeadPoseSample], at timestamp: TimeInterval) -> HeadGestureClassifierOutput {
        guard let primary = Self.selectPrimaryFace(from: samples) else {
            return processNoFace(at: timestamp)
        }
        return process(primary)
    }

    /// Processes a frame where no valid face observation was available.
    public func processNoFace(at timestamp: TimeInterval) -> HeadGestureClassifierOutput {
        if firstMissingFaceTimestamp == nil {
            firstMissingFaceTimestamp = timestamp
        }

        let referenceTimestamp = lastValidTimestamp ?? firstMissingFaceTimestamp ?? timestamp
        if timestamp - referenceTimestamp > Self.noFaceTimeout {
            switch guidedPhase {
            case .idle:
                resetForLossOfTracking()
                inNoFaceState = true
                return HeadGestureClassifierOutput(event: nil, status: .noFace, dyaw: 0, dpitch: 0)
            case .neutral:
                calibrationYaws.removeAll(keepingCapacity: false)
                calibrationPitches.removeAll(keepingCapacity: false)
                guidedPhase = .neutral(startTime: nil)
                inNoFaceState = true
                return HeadGestureClassifierOutput(
                    event: nil,
                    status: .noFace,
                    dyaw: 0,
                    dpitch: 0,
                    isCooldown: true,
                    calibrationStep: .neutral(progress: 0)
                )
            case .nod(let dipsCompleted, _, _, _, let maxDipPeak, _):
                inNoFaceState = true
                return HeadGestureClassifierOutput(
                    event: nil,
                    status: .noFace,
                    dyaw: 0,
                    dpitch: 0,
                    isCooldown: true,
                    calibrationStep: .nod(progress: Double(dipsCompleted) / 2.0, peakAmplitude: maxDipPeak)
                )
            case .shake(_, _, _, _, let peakSpan, let reversalDetectedAt):
                inNoFaceState = true
                let progress = reversalDetectedAt != nil ? 0.85 : 0.0
                return HeadGestureClassifierOutput(
                    event: nil,
                    status: .noFace,
                    dyaw: 0,
                    dpitch: 0,
                    isCooldown: true,
                    calibrationStep: .shake(progress: progress, peakSpan: peakSpan)
                )
            }
        }

        return currentIntermediateOutput()
    }

    /// Processes a single head-pose sample and returns tracking status, smoothed deltas, and any detected gesture.
    public func process(_ sample: HeadPoseSample) -> HeadGestureClassifierOutput {
        guard sample.confidence >= Self.minimumConfidence,
              sample.boundingArea > 0,
              sample.yaw.isFinite,
              sample.pitch.isFinite else {
            return processNoFace(at: sample.timestamp)
        }

        firstMissingFaceTimestamp = nil
        inNoFaceState = false
        lastValidTimestamp = sample.timestamp

        if guidedPhase != .idle {
            return processGuidedCalibration(sample)
        }

        let exceedsAbsoluteYaw = abs(sample.yaw) > Self.lookAwayYawLimit
        let exceedsRelativeYaw: Bool
        if let baselineYaw {
            exceedsRelativeYaw = abs(sample.yaw - baselineYaw) > Self.lookAwayYawLimit
        } else {
            exceedsRelativeYaw = false
        }

        if exceedsAbsoluteYaw || exceedsRelativeYaw {
            if lookAwayStartTimestamp == nil {
                lookAwayStartTimestamp = sample.timestamp
            }
            if let start = lookAwayStartTimestamp, sample.timestamp - start >= Self.lookAwayHoldDuration {
                resetForLookAway()
                return HeadGestureClassifierOutput(event: nil, status: .pausedLookingAway, dyaw: 0, dpitch: 0)
            }
            // Brief wide turn (e.g. a vigorous head shake): pause oscillation trigger for this frame without wiping state.
            return currentIntermediateOutput()
        }

        lookAwayStartTimestamp = nil
        if isPausedLookingAway {
            isPausedLookingAway = false
        }

        if baselineYaw == nil || baselinePitch == nil {
            if calibrationStartTimestamp == nil {
                calibrationStartTimestamp = sample.timestamp
            }
            calibrationYaws.append(sample.yaw)
            calibrationPitches.append(sample.pitch)

            let start = calibrationStartTimestamp ?? sample.timestamp
            if sample.timestamp - start < Self.calibrationDuration - 1e-6 {
                return HeadGestureClassifierOutput(event: nil, status: .calibrating, dyaw: 0, dpitch: 0)
            }

            baselineYaw = Self.median(calibrationYaws)
            baselinePitch = Self.median(calibrationPitches)
            calibrationStartTimestamp = nil
            calibrationYaws.removeAll(keepingCapacity: false)
            calibrationPitches.removeAll(keepingCapacity: false)
        }

        let currentBaselineYaw = baselineYaw ?? sample.yaw
        let currentBaselinePitch = baselinePitch ?? sample.pitch

        let rawDyaw = sample.yaw - currentBaselineYaw
        let rawDpitch = sample.pitch - currentBaselinePitch

        if !hasSmoothedSample {
            smoothedDyaw = rawDyaw
            smoothedDpitch = rawDpitch
            hasSmoothedSample = true
        } else {
            smoothedDyaw = Self.emaAlpha * rawDyaw + (1.0 - Self.emaAlpha) * smoothedDyaw
            smoothedDpitch = Self.emaAlpha * rawDpitch + (1.0 - Self.emaAlpha) * smoothedDpitch
        }

        // Slowly adapt neutral baselines during idle posture without absorbing deliberate gestures or active nods.
        if nodPhase == .neutral,
           abs(rawDyaw) < Self.idleAdaptationThreshold,
           abs(rawDpitch) < Self.idleAdaptationThreshold,
           abs(smoothedDyaw) < Self.idleAdaptationThreshold,
           abs(smoothedDpitch) < Self.idleAdaptationThreshold {
            baselineYaw = (1.0 - Self.idleBaselineAlpha) * currentBaselineYaw + Self.idleBaselineAlpha * sample.yaw
            baselinePitch = (1.0 - Self.idleBaselineAlpha) * currentBaselinePitch + Self.idleBaselineAlpha * sample.pitch
        }

        let trackingStatus = HeadPoseStatus.tracking(dx: smoothedDyaw, dy: smoothedDpitch)

        if let cooldownUntil {
            if sample.timestamp < cooldownUntil {
                return HeadGestureClassifierOutput(
                    event: nil,
                    status: trackingStatus,
                    dyaw: smoothedDyaw,
                    dpitch: smoothedDpitch,
                    nodProgress: 0,
                    isCooldown: true
                )
            }
            self.cooldownUntil = nil
        }

        ringBuffer.append(BufferedSample(timestamp: sample.timestamp, dyaw: smoothedDyaw, dpitch: smoothedDpitch))
        let cutoff = sample.timestamp - max(sensitivity.window, sensitivity.nodSequenceWindow)
        ringBuffer.removeAll { $0.timestamp < cutoff }

        if evaluateShakeOscillation(at: sample.timestamp) {
            ringBuffer.removeAll(keepingCapacity: true)
            nodPhase = .neutral
            cooldownUntil = sample.timestamp + sensitivity.cooldown

            return HeadGestureClassifierOutput(
                event: .shakeNo,
                status: trackingStatus,
                dyaw: smoothedDyaw,
                dpitch: smoothedDpitch,
                nodProgress: 0,
                isCooldown: true
            )
        }

        if evaluateDoubleNod(at: sample.timestamp, dpitch: smoothedDpitch) {
            ringBuffer.removeAll(keepingCapacity: true)
            nodPhase = .neutral
            cooldownUntil = sample.timestamp + sensitivity.cooldown

            return HeadGestureClassifierOutput(
                event: .nodYes,
                status: trackingStatus,
                dyaw: smoothedDyaw,
                dpitch: smoothedDpitch,
                nodProgress: 2,
                isCooldown: true
            )
        }

        return HeadGestureClassifierOutput(
            event: nil,
            status: trackingStatus,
            dyaw: smoothedDyaw,
            dpitch: smoothedDpitch,
            nodProgress: currentNodProgress,
            isCooldown: false
        )
    }

    // MARK: - Guided 3-Step Calibration

    private func processGuidedCalibration(_ sample: HeadPoseSample) -> HeadGestureClassifierOutput {
        switch guidedPhase {
        case .idle:
            return currentIntermediateOutput()

        case .neutral(let maybeStart):
            let start = maybeStart ?? sample.timestamp
            if maybeStart == nil {
                calibrationYaws.removeAll(keepingCapacity: false)
                calibrationPitches.removeAll(keepingCapacity: false)
                guidedPhase = .neutral(startTime: start)
            }

            calibrationYaws.append(sample.yaw)
            calibrationPitches.append(sample.pitch)

            let elapsed = max(0, sample.timestamp - start)
            let progress = min(1.0, elapsed / Self.guidedNeutralDuration)

            if elapsed < Self.guidedNeutralDuration - 1e-6 {
                return HeadGestureClassifierOutput(
                    event: nil,
                    status: .calibrating,
                    dyaw: 0,
                    dpitch: 0,
                    nodProgress: 0,
                    isCooldown: true,
                    calibrationStep: .neutral(progress: progress)
                )
            }

            baselineYaw = Self.median(calibrationYaws)
            baselinePitch = Self.median(calibrationPitches)
            calibrationYaws.removeAll(keepingCapacity: false)
            calibrationPitches.removeAll(keepingCapacity: false)
            smoothedDyaw = 0
            smoothedDpitch = 0
            hasSmoothedSample = false
            guidedPhase = .nod(
                dipsCompleted: 0,
                inDip: false,
                needsNeutralReset: false,
                currentDipPeak: 0,
                maxDipPeak: 0,
                dipStartTime: nil
            )

            return HeadGestureClassifierOutput(
                event: nil,
                status: .tracking(dx: 0, dy: 0),
                dyaw: 0,
                dpitch: 0,
                nodProgress: 0,
                isCooldown: true,
                calibrationStep: .nod(progress: 0, peakAmplitude: 0)
            )

        case .nod(var dipsCompleted, var inDip, var needsNeutralReset, var currentDipPeak, var maxDipPeak, var dipStartTime):
            let (dyaw, dpitch) = updateSmoothedDeltas(sample)
            let trackingStatus = HeadPoseStatus.tracking(dx: dyaw, dy: dpitch)
            let dipMagnitude = -dpitch

            if needsNeutralReset {
                if dipMagnitude < Self.guidedNodDipEntryThreshold {
                    needsNeutralReset = false
                }
            } else if !inDip {
                if dipMagnitude >= Self.guidedNodDipEntryThreshold {
                    inDip = true
                    currentDipPeak = dipMagnitude
                    dipStartTime = sample.timestamp
                }
            } else {
                if let start = dipStartTime, sample.timestamp - start > Self.guidedNodMaxHoldDuration {
                    inDip = false
                    needsNeutralReset = true
                    currentDipPeak = 0
                    dipStartTime = nil
                } else {
                    currentDipPeak = max(currentDipPeak, dipMagnitude)
                    let reboundThreshold = currentDipPeak - max(0.025, currentDipPeak * 0.45)
                    if dipMagnitude <= reboundThreshold {
                        dipsCompleted += 1
                        maxDipPeak = max(maxDipPeak, currentDipPeak)
                        inDip = false
                        currentDipPeak = 0
                        dipStartTime = nil
                    }
                }
            }

            if dipsCompleted >= 2 {
                guidedPhase = .shake(
                    nodPeak: maxDipPeak,
                    anchorYaw: dyaw,
                    minYaw: dyaw,
                    maxYaw: dyaw,
                    peakSpan: 0,
                    reversalDetectedAt: nil
                )
                return HeadGestureClassifierOutput(
                    event: nil,
                    status: trackingStatus,
                    dyaw: dyaw,
                    dpitch: dpitch,
                    nodProgress: 0,
                    isCooldown: true,
                    calibrationStep: .shake(progress: 0, peakSpan: 0)
                )
            }

            guidedPhase = .nod(
                dipsCompleted: dipsCompleted,
                inDip: inDip,
                needsNeutralReset: needsNeutralReset,
                currentDipPeak: currentDipPeak,
                maxDipPeak: maxDipPeak,
                dipStartTime: dipStartTime
            )
            return HeadGestureClassifierOutput(
                event: nil,
                status: trackingStatus,
                dyaw: dyaw,
                dpitch: dpitch,
                nodProgress: 0,
                isCooldown: true,
                calibrationStep: .nod(
                    progress: Double(dipsCompleted) / 2.0,
                    peakAmplitude: maxDipPeak
                )
            )

        case .shake(let nodPeak, let anchorYaw, var minYaw, var maxYaw, var peakSpan, var reversalDetectedAt):
            let (dyaw, dpitch) = updateSmoothedDeltas(sample)
            let trackingStatus = HeadPoseStatus.tracking(dx: dyaw, dy: dpitch)

            minYaw = min(minYaw, dyaw)
            maxYaw = max(maxYaw, dyaw)
            peakSpan = max(peakSpan, maxYaw - minYaw)

            let movedLeft = (anchorYaw - minYaw) >= Self.guidedShakeSideExcursion
            let movedRight = (maxYaw - anchorYaw) >= Self.guidedShakeSideExcursion
            let hasBothSides = movedLeft && movedRight && peakSpan >= Self.guidedShakeMinSpan

            if hasBothSides && reversalDetectedAt == nil {
                reversalDetectedAt = sample.timestamp
            }

            if let reversalTime = reversalDetectedAt {
                let elapsedSinceReversal = sample.timestamp - reversalTime
                let settledNearAnchor = abs(dyaw - anchorYaw) <= Self.guidedShakeSettleTolerance
                if elapsedSinceReversal >= Self.guidedShakeSettleDuration || settledNearAnchor {
                    let calibratedNod = min(0.16, max(0.065, nodPeak * 0.65))
                    let calibratedShake = min(0.26, max(0.11, peakSpan * 0.38))
                    let calibration = PersonalHeadCalibration(
                        nodThreshold: calibratedNod,
                        shakeThreshold: calibratedShake,
                        calibratedAt: .now
                    )
                    customCalibration = calibration
                    guidedPhase = .idle
                    ringBuffer.removeAll(keepingCapacity: false)
                    nodPhase = .neutral
                    cooldownUntil = sample.timestamp + sensitivity.cooldown

                    return HeadGestureClassifierOutput(
                        event: nil,
                        status: trackingStatus,
                        dyaw: dyaw,
                        dpitch: dpitch,
                        nodProgress: 0,
                        isCooldown: true,
                        calibrationStep: .completed(calibration)
                    )
                }
            }

            guidedPhase = .shake(
                nodPeak: nodPeak,
                anchorYaw: anchorYaw,
                minYaw: minYaw,
                maxYaw: maxYaw,
                peakSpan: peakSpan,
                reversalDetectedAt: reversalDetectedAt
            )

            let progress: Double
            if reversalDetectedAt != nil {
                progress = 0.85
            } else if movedLeft || movedRight {
                progress = 0.45
            } else {
                progress = 0.0
            }

            return HeadGestureClassifierOutput(
                event: nil,
                status: trackingStatus,
                dyaw: dyaw,
                dpitch: dpitch,
                nodProgress: 0,
                isCooldown: true,
                calibrationStep: .shake(progress: progress, peakSpan: peakSpan)
            )
        }
    }

    private func updateSmoothedDeltas(_ sample: HeadPoseSample) -> (dyaw: Double, dpitch: Double) {
        let currentBaselineYaw = baselineYaw ?? sample.yaw
        let currentBaselinePitch = baselinePitch ?? sample.pitch
        let rawDyaw = sample.yaw - currentBaselineYaw
        let rawDpitch = sample.pitch - currentBaselinePitch

        if !hasSmoothedSample {
            smoothedDyaw = rawDyaw
            smoothedDpitch = rawDpitch
            hasSmoothedSample = true
        } else {
            smoothedDyaw = Self.emaAlpha * rawDyaw + (1.0 - Self.emaAlpha) * smoothedDyaw
            smoothedDpitch = Self.emaAlpha * rawDpitch + (1.0 - Self.emaAlpha) * smoothedDpitch
        }
        return (smoothedDyaw, smoothedDpitch)
    }

    // MARK: - Helpers

    private var currentNodProgress: Int {
        switch nodPhase {
        case .neutral, .firstDip:
            return 0
        case .awaitingSecondDip, .secondDip:
            return 1
        }
    }

    private func evaluateShakeOscillation(at timestamp: TimeInterval) -> Bool {
        let shakeCutoff = timestamp - sensitivity.window
        let shakeSamples = ringBuffer.filter { $0.timestamp >= shakeCutoff }
        guard shakeSamples.count >= 3 else { return false }

        var maxYaw = -Double.infinity
        var minYaw = Double.infinity
        var maxPitch = -Double.infinity
        var minPitch = Double.infinity

        for entry in shakeSamples {
            if entry.dyaw > maxYaw { maxYaw = entry.dyaw }
            if entry.dyaw < minYaw { minYaw = entry.dyaw }
            if entry.dpitch > maxPitch { maxPitch = entry.dpitch }
            if entry.dpitch < minPitch { minPitch = entry.dpitch }
        }

        let yawSpan = maxYaw - minYaw
        let pitchSpan = maxPitch - minPitch

        // Allow asymmetric / slightly off-center shakes while rejecting one-way glances back to center.
        let threshold = effectiveShakeThreshold
        let minSideExcursion = threshold * 0.45
        let requiredSpan = threshold * 1.65

        let hasTwoSidedShake = minYaw <= -minSideExcursion
            && maxYaw >= minSideExcursion
            && yawSpan >= requiredSpan

        return hasTwoSidedShake && pitchSpan < yawSpan * 0.90
    }

    private func evaluateDoubleNod(at timestamp: TimeInterval, dpitch: Double) -> Bool {
        let threshold = effectiveNodThreshold

        switch nodPhase {
        case .neutral:
            // Require downward chin dip first (dpitch <= -threshold); chin-up-first does not start a nod.
            if dpitch <= -threshold {
                nodPhase = .firstDip(sign: -1.0, peakExcursion: abs(dpitch), startTime: timestamp)
            }
            return false

        case .firstDip(let sign, var peakExcursion, let startTime):
            if timestamp - startTime > Self.maxSingleDipDuration {
                nodPhase = .neutral
                return false
            }

            let signed = dpitch * sign
            if signed > peakExcursion {
                peakExcursion = signed
                nodPhase = .firstDip(sign: sign, peakExcursion: peakExcursion, startTime: startTime)
            }

            let requiredRebound = max(threshold * 0.45, peakExcursion * 0.45)
            if signed <= peakExcursion - requiredRebound {
                guard isPitchDominant(since: startTime, peakPitch: peakExcursion) else {
                    nodPhase = .neutral
                    return false
                }
                nodPhase = .awaitingSecondDip(sign: sign, completedAt: timestamp, anchorPitch: dpitch)
            }
            return false

        case .awaitingSecondDip(let sign, let completedAt, var anchorPitch):
            if timestamp - completedAt > sensitivity.nodSequenceWindow {
                nodPhase = .neutral
                return false
            }

            // Track further return toward neutral as the new anchor before the 2nd dip starts.
            if (dpitch - anchorPitch) * sign < 0 {
                anchorPitch = dpitch
                nodPhase = .awaitingSecondDip(sign: sign, completedAt: completedAt, anchorPitch: anchorPitch)
            }

            let relativeExcursion = (dpitch - anchorPitch) * sign
            let absoluteExcursion = dpitch * sign
            let secondDipTrigger = max(threshold * 0.85, 0.05)

            if relativeExcursion >= secondDipTrigger || absoluteExcursion >= threshold {
                let peak = max(relativeExcursion, absoluteExcursion)
                nodPhase = .secondDip(
                    sign: sign,
                    firstCompletedAt: completedAt,
                    anchorPitch: anchorPitch,
                    peakExcursion: peak,
                    startTime: timestamp
                )
            }
            return false

        case .secondDip(let sign, let firstCompletedAt, let anchorPitch, var peakExcursion, let startTime):
            if timestamp - firstCompletedAt > sensitivity.nodSequenceWindow ||
               timestamp - startTime > Self.maxSingleDipDuration {
                nodPhase = .neutral
                return false
            }

            let currentExcursion = max((dpitch - anchorPitch) * sign, dpitch * sign)
            if currentExcursion > peakExcursion {
                peakExcursion = currentExcursion
                nodPhase = .secondDip(
                    sign: sign,
                    firstCompletedAt: firstCompletedAt,
                    anchorPitch: anchorPitch,
                    peakExcursion: peakExcursion,
                    startTime: startTime
                )
            }

            let requiredSecondRebound = max(0.025, peakExcursion * 0.32)
            if currentExcursion <= peakExcursion - requiredSecondRebound {
                return isPitchDominant(since: startTime, peakPitch: peakExcursion)
            }
            return false
        }
    }

    private func isPitchDominant(since startTime: TimeInterval, peakPitch: Double) -> Bool {
        let recent = ringBuffer.filter { $0.timestamp >= startTime - 0.10 }
        let peakAbsYaw = recent.reduce(0.0) { max($0, abs($1.dyaw)) }
        return peakAbsYaw < max(peakPitch, effectiveNodThreshold) * Self.nodAxisIsolationRatio
    }

    private func resetTransientState() {
        lastValidTimestamp = nil
        firstMissingFaceTimestamp = nil
        calibrationStartTimestamp = nil
        calibrationYaws.removeAll(keepingCapacity: false)
        calibrationPitches.removeAll(keepingCapacity: false)
        baselineYaw = nil
        baselinePitch = nil
        smoothedDyaw = 0
        smoothedDpitch = 0
        hasSmoothedSample = false
        ringBuffer.removeAll(keepingCapacity: false)
        nodPhase = .neutral
        lookAwayStartTimestamp = nil
        cooldownUntil = nil
        isPausedLookingAway = false
        inNoFaceState = false
    }

    private func resetForLossOfTracking() {
        calibrationStartTimestamp = nil
        calibrationYaws.removeAll(keepingCapacity: false)
        calibrationPitches.removeAll(keepingCapacity: false)
        baselineYaw = nil
        baselinePitch = nil
        smoothedDyaw = 0
        smoothedDpitch = 0
        hasSmoothedSample = false
        ringBuffer.removeAll(keepingCapacity: false)
        nodPhase = .neutral
        lookAwayStartTimestamp = nil
        cooldownUntil = nil
        isPausedLookingAway = false
    }

    private func resetForLookAway() {
        resetForLossOfTracking()
        isPausedLookingAway = true
    }

    private func currentIntermediateOutput() -> HeadGestureClassifierOutput {
        switch guidedPhase {
        case .idle:
            break
        case .neutral:
            return HeadGestureClassifierOutput(
                event: nil,
                status: inNoFaceState ? .noFace : .calibrating,
                dyaw: 0,
                dpitch: 0,
                isCooldown: true,
                calibrationStep: .neutral(progress: 0)
            )
        case .nod(let dipsCompleted, _, _, _, let maxDipPeak, _):
            return HeadGestureClassifierOutput(
                event: nil,
                status: inNoFaceState ? .noFace : .tracking(dx: smoothedDyaw, dy: smoothedDpitch),
                dyaw: smoothedDyaw,
                dpitch: smoothedDpitch,
                isCooldown: true,
                calibrationStep: .nod(progress: Double(dipsCompleted) / 2.0, peakAmplitude: maxDipPeak)
            )
        case .shake(_, let anchorYaw, let minYaw, let maxYaw, let peakSpan, let reversalDetectedAt):
            let movedLeft = (anchorYaw - minYaw) >= Self.guidedShakeSideExcursion
            let movedRight = (maxYaw - anchorYaw) >= Self.guidedShakeSideExcursion
            let progress: Double = reversalDetectedAt != nil ? 0.85 : ((movedLeft || movedRight) ? 0.45 : 0.0)
            return HeadGestureClassifierOutput(
                event: nil,
                status: inNoFaceState ? .noFace : .tracking(dx: smoothedDyaw, dy: smoothedDpitch),
                dyaw: smoothedDyaw,
                dpitch: smoothedDpitch,
                isCooldown: true,
                calibrationStep: .shake(progress: progress, peakSpan: peakSpan)
            )
        }

        if inNoFaceState {
            return HeadGestureClassifierOutput(event: nil, status: .noFace, dyaw: 0, dpitch: 0)
        }
        if isPausedLookingAway {
            return HeadGestureClassifierOutput(event: nil, status: .pausedLookingAway, dyaw: 0, dpitch: 0)
        }
        if baselineYaw != nil, baselinePitch != nil {
            return HeadGestureClassifierOutput(
                event: nil,
                status: .tracking(dx: smoothedDyaw, dy: smoothedDpitch),
                dyaw: smoothedDyaw,
                dpitch: smoothedDpitch,
                nodProgress: currentNodProgress,
                isCooldown: false
            )
        }
        return HeadGestureClassifierOutput(event: nil, status: .calibrating, dyaw: 0, dpitch: 0)
    }

    private static func median(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        let mid = sorted.count / 2
        if sorted.count.isMultiple(of: 2) {
            return (sorted[mid - 1] + sorted[mid]) * 0.5
        }
        return sorted[mid]
    }
}
