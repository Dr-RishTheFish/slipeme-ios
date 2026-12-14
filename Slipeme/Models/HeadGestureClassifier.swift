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
            return "sparkles"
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
            return "pause.circle"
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
            return 0.19
        case .deliberate:
            return 0.25
        }
    }

    public var nodThreshold: Double {
        switch self {
        case .responsive:
            return 0.11
        case .balanced:
            return 0.14
        case .deliberate:
            return 0.19
        }
    }

    public var window: TimeInterval {
        switch self {
        case .responsive:
            return 0.85
        case .balanced:
            return 0.75
        case .deliberate:
            return 0.70
        }
    }

    public var cooldown: TimeInterval {
        switch self {
        case .responsive:
            return 0.85
        case .balanced:
            return 1.00
        case .deliberate:
            return 1.20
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

/// Output produced by processing a sample frame through `HeadGestureClassifier`.
public struct HeadGestureClassifierOutput: Equatable, Sendable {
    public let event: HeadGestureEvent?
    public let status: HeadPoseStatus
    public let dyaw: Double
    public let dpitch: Double

    public init(
        event: HeadGestureEvent?,
        status: HeadPoseStatus,
        dyaw: Double,
        dpitch: Double
    ) {
        self.event = event
        self.status = status
        self.dyaw = dyaw
        self.dpitch = dpitch
    }
}

/// Pure signal-processing state machine that detects crisp nods and shakes from head-pose samples.
public final class HeadGestureClassifier {
    public static let minimumConfidence: Float = 0.70
    public static let noFaceTimeout: TimeInterval = 0.50
    public static let lookAwayYawLimit: Double = 0.61
    public static let calibrationDuration: TimeInterval = 0.40
    public static let idleAdaptationThreshold: Double = 0.06
    public static let idleBaselineAlpha: Double = 0.02
    public static let emaAlpha: Double = 0.35
    public static let axisIsolationRatio: Double = 0.65

    private struct BufferedSample {
        let timestamp: TimeInterval
        let dyaw: Double
        let dpitch: Double
    }

    public var sensitivity: HeadGestureSensitivity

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
    private var cooldownUntil: TimeInterval?
    private var isPausedLookingAway: Bool = false
    private var inNoFaceState: Bool = false

    public init(sensitivity: HeadGestureSensitivity = .balanced) {
        self.sensitivity = sensitivity
    }

    /// Selects the largest foreground face by normalized bounding area.
    public static func selectPrimaryFace(from samples: [HeadPoseSample]) -> HeadPoseSample? {
        samples
            .filter { $0.boundingArea > 0 && $0.yaw.isFinite && $0.pitch.isFinite }
            .max { $0.boundingArea < $1.boundingArea }
    }

    /// Resets calibration, baselines, smoothing, and oscillation buffers.
    public func reset() {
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
        cooldownUntil = nil
        isPausedLookingAway = false
        inNoFaceState = false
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
            resetForLossOfTracking()
            inNoFaceState = true
            return HeadGestureClassifierOutput(event: nil, status: .noFace, dyaw: 0, dpitch: 0)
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

        let exceedsAbsoluteYaw = abs(sample.yaw) > Self.lookAwayYawLimit
        let exceedsRelativeYaw: Bool
        if let baselineYaw {
            exceedsRelativeYaw = abs(sample.yaw - baselineYaw) > Self.lookAwayYawLimit
        } else {
            exceedsRelativeYaw = false
        }

        if exceedsAbsoluteYaw || exceedsRelativeYaw {
            resetForLookAway()
            return HeadGestureClassifierOutput(event: nil, status: .pausedLookingAway, dyaw: 0, dpitch: 0)
        }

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

        // Slowly adapt neutral baselines during idle posture without absorbing deliberate gestures.
        if abs(rawDyaw) < Self.idleAdaptationThreshold,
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
                    dpitch: smoothedDpitch
                )
            }
            self.cooldownUntil = nil
        }

        ringBuffer.append(BufferedSample(timestamp: sample.timestamp, dyaw: smoothedDyaw, dpitch: smoothedDpitch))
        let cutoff = sample.timestamp - sensitivity.window
        ringBuffer.removeAll { $0.timestamp < cutoff }

        guard let detectedEvent = evaluateOscillation() else {
            return HeadGestureClassifierOutput(
                event: nil,
                status: trackingStatus,
                dyaw: smoothedDyaw,
                dpitch: smoothedDpitch
            )
        }

        ringBuffer.removeAll(keepingCapacity: true)
        cooldownUntil = sample.timestamp + sensitivity.cooldown

        return HeadGestureClassifierOutput(
            event: detectedEvent,
            status: trackingStatus,
            dyaw: smoothedDyaw,
            dpitch: smoothedDpitch
        )
    }

    // MARK: - Helpers

    private func evaluateOscillation() -> HeadGestureEvent? {
        guard ringBuffer.count >= 2 else { return nil }

        var maxYaw = -Double.infinity
        var minYaw = Double.infinity
        var maxPitch = -Double.infinity
        var minPitch = Double.infinity

        for entry in ringBuffer {
            if entry.dyaw > maxYaw { maxYaw = entry.dyaw }
            if entry.dyaw < minYaw { minYaw = entry.dyaw }
            if entry.dpitch > maxPitch { maxPitch = entry.dpitch }
            if entry.dpitch < minPitch { minPitch = entry.dpitch }
        }

        let peakAbsYaw = max(abs(maxYaw), abs(minYaw))
        let peakAbsPitch = max(abs(maxPitch), abs(minPitch))

        let hasShake = maxYaw >= sensitivity.shakeThreshold && minYaw <= -sensitivity.shakeThreshold
        let hasNod = maxPitch >= sensitivity.nodThreshold && minPitch <= -sensitivity.nodThreshold

        if hasShake, peakAbsPitch < peakAbsYaw * Self.axisIsolationRatio {
            return .shakeNo
        }
        if hasNod, peakAbsYaw < peakAbsPitch * Self.axisIsolationRatio {
            return .nodYes
        }
        return nil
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
        cooldownUntil = nil
        isPausedLookingAway = false
    }

    private func resetForLookAway() {
        resetForLossOfTracking()
        isPausedLookingAway = true
    }

    private func currentIntermediateOutput() -> HeadGestureClassifierOutput {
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
                dpitch: smoothedDpitch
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
