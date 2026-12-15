import AVFoundation
import CoreGraphics
import CoreMotion
import Foundation
import Observation
import Vision

/// Unified Hands-Free head-gesture service supporting AirPods CoreMotion gyro with front-camera Vision landmarks fallback.
@MainActor
@Observable
public final class UnifiedHeadPoseService {
    private static let cameraCalibrationKey = "com.slipeme.ios.calibration.camera"
    private static let airPodsCalibrationKey = "com.slipeme.ios.calibration.airpods"

    public var isEnabled: Bool = false
    public var isPaused: Bool = false
    public var sourceMode: HandsFreeSourceMode = .auto {
        didSet {
            guard oldValue != sourceMode else { return }
            motionWorker.resetBaseline()
            cameraWorker.resetClassifier()
            syncActiveCalibrationForCurrentContext()
            if isEnabled {
                applyActiveSource()
            }
        }
    }
    public var activeSource: ActiveTrackingSource = .none {
        didSet {
            guard oldValue != activeSource else { return }
            syncActiveCalibrationForCurrentContext()
        }
    }
    public var isAirPodsConnected: Bool = false {
        didSet {
            guard oldValue != isAirPodsConnected else { return }
            syncActiveCalibrationForCurrentContext()
        }
    }
    public var status: HeadPoseStatus = .inactive
    public var sensitivity: HeadGestureSensitivity = .balanced {
        didSet {
            motionWorker.setSensitivity(sensitivity)
            cameraWorker.setSensitivity(sensitivity)
        }
    }
    public var invertMapping: Bool = false
    public var liveTilt: CGPoint = .zero
    public var nodProgress: Int = 0
    public var isReadyForGesture: Bool = false
    public var previewSession: AVCaptureSession?
    public var faceMapping: FaceMappingSnapshot?
    public var calibrationStep: HeadCalibrationStep = .idle
    public var activeCalibration: PersonalHeadCalibration?
    public var onGesture: ((HeadGestureEvent) -> Void)?

    public var isAirPodsAvailable: Bool {
        motionWorker.isAvailable
    }

    private let userDefaults: UserDefaults
    private let motionWorker: HeadphoneMotionWorker
    private let cameraWorker: CameraCaptureWorker
    private var cameraAuthorizationTask: Task<Void, Never>?
    private var pendingGuidedCalibration: Bool = false

    public init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults

        let savedCameraCalibration = Self.loadCalibration(forKey: Self.cameraCalibrationKey, from: userDefaults)
        let savedAirPodsCalibration = Self.loadCalibration(forKey: Self.airPodsCalibrationKey, from: userDefaults)

        self.motionWorker = HeadphoneMotionWorker(
            sensitivity: .balanced,
            customCalibration: savedAirPodsCalibration
        )
        self.cameraWorker = CameraCaptureWorker(
            sensitivity: .balanced,
            customCalibration: savedCameraCalibration
        )

        self.motionWorker.setCallbacks(
            onOutput: { [weak self] output in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        self?.handleWorkerOutput(output, from: .airPods)
                    }
                }
            },
            onConnectionChanged: { [weak self] connected in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        self?.handleAirPodsConnectionChanged(connected)
                    }
                }
            },
            onPermissionDenied: { [weak self] in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        self?.handleAirPodsPermissionDenied()
                    }
                }
            },
            onUnavailable: { [weak self] in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        self?.handleAirPodsUnavailable()
                    }
                }
            }
        )

        self.cameraWorker.setCallbacks(
            onOutput: { [weak self] output, mapping in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        self?.handleCameraOutput(output, mapping: mapping)
                    }
                }
            },
            onSessionChanged: { [weak self] sessionBox in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        self?.previewSession = sessionBox.session
                    }
                }
            },
            onUnavailable: { [weak self] in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        self?.handleCameraUnavailable()
                    }
                }
            }
        )

        syncActiveCalibrationForCurrentContext()
    }

    deinit {
        motionWorker.stopAll()
        cameraWorker.stop()
    }

    /// Pure source-resolution rule suitable for deterministic unit tests.
    nonisolated public static func resolveActiveSource(
        mode: HandsFreeSourceMode,
        airPodsConnected: Bool,
        airPodsAvailable: Bool
    ) -> ActiveTrackingSource {
        switch mode {
        case .auto:
            return (airPodsAvailable && airPodsConnected) ? .airPods : .camera
        case .airPodsOnly:
            return .airPods
        case .cameraOnly:
            return .camera
        }
    }

    /// Computes relative `(yaw, pitch)` angles of `current` with respect to `reference` attitude.
    nonisolated public static func relativeAngles(
        current: CMAttitude,
        reference: CMAttitude
    ) -> (yaw: Double, pitch: Double) {
        guard let relativeAttitude = current.copy() as? CMAttitude else {
            return (current.yaw - reference.yaw, current.pitch - reference.pitch)
        }
        relativeAttitude.multiply(byInverseOf: reference)
        return (yaw: relativeAttitude.yaw, pitch: relativeAttitude.pitch)
    }

    public func setEnabled(_ enabled: Bool) {
        if !enabled {
            stop()
            return
        }

        let needsRestart = !isEnabled
            || status == .permissionDenied
            || status == .cameraUnavailable
            || status == .inactive
            || activeSource == .none

        guard needsRestart else { return }

        isEnabled = true
        if sourceMode != .cameraOnly && motionWorker.isAvailable {
            motionWorker.startConnectionMonitoring()
        }
        applyActiveSource()
    }

    public func setPaused(_ paused: Bool) {
        guard isPaused != paused else { return }
        isPaused = paused

        guard isEnabled else { return }
        motionWorker.setPaused(paused)
        cameraWorker.setPaused(paused)

        if paused {
            liveTilt = .zero
            nodProgress = 0
            isReadyForGesture = false
            faceMapping = nil
            if isGuidedCalibrationInProgress {
                pendingGuidedCalibration = true
                calibrationStep = .neutral(progress: 0)
            }
            if status != .permissionDenied && status != .cameraUnavailable {
                status = .inactive
            }
        } else {
            applyActiveSource()
        }
    }

    public func setSourceMode(_ mode: HandsFreeSourceMode) {
        guard sourceMode != mode else { return }
        sourceMode = mode
    }

    public func stop() {
        cameraAuthorizationTask?.cancel()
        cameraAuthorizationTask = nil
        pendingGuidedCalibration = false
        isEnabled = false
        activeSource = .none
        isAirPodsConnected = false
        status = .inactive
        liveTilt = .zero
        nodProgress = 0
        isReadyForGesture = false
        previewSession = nil
        faceMapping = nil
        calibrationStep = .idle
        motionWorker.stopAll()
        cameraWorker.stop()
    }

    // MARK: - Guided Calibration & Recenter

    /// Starts the 3-step guided calibration (`Neutral` -> `Nod` -> `Shake`) for the active tracking source.
    public func startGuidedCalibration() {
        if !isEnabled {
            pendingGuidedCalibration = true
            calibrationStep = .neutral(progress: 0)
            setEnabled(true)
            return
        }

        pendingGuidedCalibration = true
        calibrationStep = .neutral(progress: 0)
        nodProgress = 0
        isReadyForGesture = false

        guard !isPaused else { return }

        switch activeSource {
        case .airPods:
            motionWorker.startGuidedCalibration()
            pendingGuidedCalibration = false
        case .camera:
            cameraWorker.startGuidedCalibration()
            pendingGuidedCalibration = false
        case .none:
            applyActiveSource()
        }
    }

    private var isGuidedCalibrationInProgress: Bool {
        switch calibrationStep {
        case .neutral, .nod, .shake:
            return true
        case .idle, .completed:
            return false
        }
    }

    /// Cancels an active guided calibration flow or dismisses the completion card without losing saved thresholds.
    public func cancelGuidedCalibration() {
        pendingGuidedCalibration = false
        calibrationStep = .idle
        motionWorker.cancelGuidedCalibration()
        cameraWorker.cancelGuidedCalibration()
    }

    /// Clears the saved personal calibration profile for the active source, reverting to sensitivity presets.
    public func resetCalibration() {
        pendingGuidedCalibration = false
        calibrationStep = .idle

        let target = effectiveCalibrationTargetSource()
        switch target {
        case .airPods:
            Self.saveCalibration(nil, forKey: Self.airPodsCalibrationKey, to: userDefaults)
            motionWorker.setCustomCalibration(nil)
        case .camera, .none:
            Self.saveCalibration(nil, forKey: Self.cameraCalibrationKey, to: userDefaults)
            cameraWorker.setCustomCalibration(nil)
        }
        syncActiveCalibrationForCurrentContext()
    }

    /// Re-centers neutral head pose immediately while keeping any active personal calibration profile.
    public func recenterPose() {
        liveTilt = .zero
        nodProgress = 0
        isReadyForGesture = false
        motionWorker.recenter()
        cameraWorker.recenter()
        if isEnabled, !isPaused, status != .permissionDenied, status != .cameraUnavailable {
            status = .calibrating
        }
    }

    // MARK: - Pipeline Switching

    private func applyActiveSource() {
        guard isEnabled else { return }

        let targetSource = Self.resolveActiveSource(
            mode: sourceMode,
            airPodsConnected: isAirPodsConnected,
            airPodsAvailable: motionWorker.isAvailable
        )

        switch targetSource {
        case .airPods:
            cameraAuthorizationTask?.cancel()
            cameraAuthorizationTask = nil
            cameraWorker.stop()
            previewSession = nil
            faceMapping = nil
            activeSource = .airPods
            startAirPodsPipeline()

        case .camera:
            motionWorker.stopMotionUpdates()
            if sourceMode == .auto && motionWorker.isAvailable {
                motionWorker.startConnectionMonitoring()
            } else if sourceMode == .cameraOnly {
                motionWorker.stopConnectionMonitoring()
            }
            activeSource = .camera
            startCameraPipelineWithAuthorization()

        case .none:
            motionWorker.stopMotionUpdates()
            cameraWorker.stop()
            previewSession = nil
            faceMapping = nil
            activeSource = .none
            status = .inactive
            liveTilt = .zero
            nodProgress = 0
            isReadyForGesture = false
        }
    }

    private func startAirPodsPipeline() {
        guard isEnabled, activeSource == .airPods else { return }

        switch CMHeadphoneMotionManager.authorizationStatus() {
        case .denied, .restricted:
            motionWorker.stopMotionUpdates()
            if sourceMode == .auto {
                activeSource = .camera
                startCameraPipelineWithAuthorization()
            } else {
                status = .permissionDenied
                liveTilt = .zero
                nodProgress = 0
                isReadyForGesture = false
            }
            return
        case .notDetermined, .authorized:
            break
        @unknown default:
            motionWorker.stopMotionUpdates()
            status = .permissionDenied
            liveTilt = .zero
            nodProgress = 0
            isReadyForGesture = false
            return
        }

        guard motionWorker.isAvailable else {
            motionWorker.stopMotionUpdates()
            if sourceMode == .auto {
                activeSource = .camera
                startCameraPipelineWithAuthorization()
            } else {
                status = .cameraUnavailable
                liveTilt = .zero
                nodProgress = 0
                isReadyForGesture = false
            }
            return
        }

        motionWorker.startConnectionMonitoring()
        motionWorker.setSensitivity(sensitivity)
        motionWorker.setPaused(isPaused)

        if isPaused {
            status = .inactive
            liveTilt = .zero
            nodProgress = 0
            isReadyForGesture = false
            return
        }

        if sourceMode == .airPodsOnly && !isAirPodsConnected {
            status = .noFace
            liveTilt = .zero
            nodProgress = 0
            isReadyForGesture = false
            motionWorker.startMotionUpdates()
            if pendingGuidedCalibration || isGuidedCalibrationInProgress {
                motionWorker.startGuidedCalibration()
                pendingGuidedCalibration = false
            }
            return
        }

        status = .calibrating
        liveTilt = .zero
        nodProgress = 0
        isReadyForGesture = false
        motionWorker.startMotionUpdates()
        if pendingGuidedCalibration || isGuidedCalibrationInProgress {
            motionWorker.startGuidedCalibration()
            pendingGuidedCalibration = false
        }
    }

    private func startCameraPipelineWithAuthorization() {
        guard isEnabled, activeSource == .camera else { return }
        cameraAuthorizationTask?.cancel()

        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            startCameraWorker()

        case .notDetermined:
            status = isPaused ? .inactive : .calibrating
            liveTilt = .zero
            nodProgress = 0
            isReadyForGesture = false
            cameraAuthorizationTask = Task { [weak self] in
                let granted = await AVCaptureDevice.requestAccess(for: .video)
                guard let self,
                      !Task.isCancelled,
                      self.isEnabled,
                      self.activeSource == .camera else {
                    return
                }
                if granted {
                    self.startCameraWorker()
                } else {
                    self.status = .permissionDenied
                    self.liveTilt = .zero
                    self.pendingGuidedCalibration = false
                    self.calibrationStep = .idle
                }
            }

        case .denied, .restricted:
            status = .permissionDenied
            liveTilt = .zero
            nodProgress = 0
            isReadyForGesture = false
            pendingGuidedCalibration = false
            calibrationStep = .idle

        @unknown default:
            status = .permissionDenied
            liveTilt = .zero
            nodProgress = 0
            isReadyForGesture = false
            pendingGuidedCalibration = false
            calibrationStep = .idle
        }
    }

    private func startCameraWorker() {
        guard isEnabled, activeSource == .camera else { return }
        status = isPaused ? .inactive : .calibrating
        liveTilt = .zero
        nodProgress = 0
        isReadyForGesture = false
        cameraWorker.setSensitivity(sensitivity)
        cameraWorker.setPaused(isPaused)
        cameraWorker.start()
        if !isPaused && (pendingGuidedCalibration || isGuidedCalibrationInProgress) {
            cameraWorker.startGuidedCalibration()
            pendingGuidedCalibration = false
        }
    }

    // MARK: - Worker Callbacks

    private func handleCameraOutput(_ output: HeadGestureClassifierOutput, mapping: FaceMappingSnapshot?) {
        guard isEnabled, !isPaused, activeSource == .camera else { return }
        if status == .permissionDenied || status == .cameraUnavailable {
            return
        }
        faceMapping = mapping
        handleWorkerOutput(output, from: .camera)
    }

    private func handleWorkerOutput(_ output: HeadGestureClassifierOutput, from source: ActiveTrackingSource) {
        guard isEnabled, !isPaused, activeSource == source else { return }
        if status == .permissionDenied || status == .cameraUnavailable {
            return
        }

        status = output.status
        nodProgress = output.nodProgress

        if output.calibrationStep != .idle {
            calibrationStep = output.calibrationStep
            if case .completed(let calibration) = output.calibrationStep {
                persistCalibration(calibration, for: source)
            }
        }

        let isHoldingCompletedOverlay: Bool
        if case .completed = calibrationStep {
            isHoldingCompletedOverlay = true
        } else {
            isHoldingCompletedOverlay = false
        }
        let isCalibratingUI = calibrationStep != .idle

        switch output.status {
        case .tracking(let dx, let dy):
            isReadyForGesture = !output.isCooldown && !isCalibratingUI
            let normalizationScale = 0.28
            liveTilt = CGPoint(
                x: max(-1.0, min(1.0, dx / normalizationScale)),
                y: max(-1.0, min(1.0, dy / normalizationScale))
            )
        default:
            isReadyForGesture = false
            liveTilt = .zero
        }

        if let event = output.event, !isCalibratingUI, !isHoldingCompletedOverlay {
            nodProgress = 0
            isReadyForGesture = false
            onGesture?(event)
        }
    }

    private func handleAirPodsConnectionChanged(_ connected: Bool) {
        guard isAirPodsConnected != connected else { return }
        isAirPodsConnected = connected
        guard isEnabled else { return }
        applyActiveSource()
    }

    private func handleAirPodsPermissionDenied() {
        guard isEnabled, activeSource == .airPods else { return }
        if sourceMode == .auto {
            applyActiveSource()
        } else {
            status = .permissionDenied
            liveTilt = .zero
            nodProgress = 0
            isReadyForGesture = false
        }
    }

    private func handleAirPodsUnavailable() {
        guard isEnabled, activeSource == .airPods else { return }
        if sourceMode == .auto {
            applyActiveSource()
        } else {
            status = .cameraUnavailable
            liveTilt = .zero
            nodProgress = 0
            isReadyForGesture = false
        }
    }

    private func handleCameraUnavailable() {
        guard isEnabled, activeSource == .camera else { return }
        status = .cameraUnavailable
        liveTilt = .zero
        nodProgress = 0
        isReadyForGesture = false
    }

    // MARK: - Calibration Persistence Helpers

    private func effectiveCalibrationTargetSource() -> ActiveTrackingSource {
        if activeSource != .none {
            return activeSource
        }
        return Self.resolveActiveSource(
            mode: sourceMode,
            airPodsConnected: isAirPodsConnected,
            airPodsAvailable: motionWorker.isAvailable
        )
    }

    private func syncActiveCalibrationForCurrentContext() {
        let target = effectiveCalibrationTargetSource()
        switch target {
        case .airPods:
            activeCalibration = Self.loadCalibration(forKey: Self.airPodsCalibrationKey, from: userDefaults)
        case .camera, .none:
            activeCalibration = Self.loadCalibration(forKey: Self.cameraCalibrationKey, from: userDefaults)
        }
    }

    private func persistCalibration(_ calibration: PersonalHeadCalibration, for source: ActiveTrackingSource) {
        switch source {
        case .airPods:
            Self.saveCalibration(calibration, forKey: Self.airPodsCalibrationKey, to: userDefaults)
            motionWorker.setCustomCalibration(calibration)
        case .camera, .none:
            Self.saveCalibration(calibration, forKey: Self.cameraCalibrationKey, to: userDefaults)
            cameraWorker.setCustomCalibration(calibration)
        }
        syncActiveCalibrationForCurrentContext()
    }

    private static func loadCalibration(forKey key: String, from defaults: UserDefaults) -> PersonalHeadCalibration? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(PersonalHeadCalibration.self, from: data)
    }

    private static func saveCalibration(_ calibration: PersonalHeadCalibration?, forKey key: String, to defaults: UserDefaults) {
        guard let calibration else {
            defaults.removeObject(forKey: key)
            return
        }
        if let encoded = try? JSONEncoder().encode(calibration) {
            defaults.set(encoded, forKey: key)
        }
    }
}

// MARK: - CoreMotion AirPods Headphone Worker

private final class HeadphoneMotionWorker: NSObject, CMHeadphoneMotionManagerDelegate, @unchecked Sendable {
    private let manager = CMHeadphoneMotionManager()
    private let motionQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "com.slipeme.ios.headphonemotion"
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .userInitiated
        return queue
    }()
    private let stateLock = NSLock()

    private var classifier: HeadGestureClassifier
    private var startingPose: CMAttitude?
    private var steadyLookAwayStartTimestamp: TimeInterval?
    private var isTrackingMotion = false
    private var isPaused = false
    private var isConnected = false

    private var onOutput: (@Sendable (HeadGestureClassifierOutput) -> Void)?
    private var onConnectionChanged: (@Sendable (Bool) -> Void)?
    private var onPermissionDenied: (@Sendable () -> Void)?
    private var onUnavailable: (@Sendable () -> Void)?

    var isAvailable: Bool {
        manager.isDeviceMotionAvailable
    }

    init(sensitivity: HeadGestureSensitivity, customCalibration: PersonalHeadCalibration? = nil) {
        self.classifier = HeadGestureClassifier(sensitivity: sensitivity, customCalibration: customCalibration)
        super.init()
    }

    func setCallbacks(
        onOutput: @escaping @Sendable (HeadGestureClassifierOutput) -> Void,
        onConnectionChanged: @escaping @Sendable (Bool) -> Void,
        onPermissionDenied: @escaping @Sendable () -> Void,
        onUnavailable: @escaping @Sendable () -> Void
    ) {
        stateLock.withLock {
            self.onOutput = onOutput
            self.onConnectionChanged = onConnectionChanged
            self.onPermissionDenied = onPermissionDenied
            self.onUnavailable = onUnavailable
        }
    }

    func startConnectionMonitoring() {
        guard manager.isDeviceMotionAvailable else { return }
        manager.delegate = self
        if !manager.isConnectionStatusActive {
            manager.startConnectionStatusUpdates()
        }
    }

    func stopConnectionMonitoring() {
        if manager.isConnectionStatusActive {
            manager.stopConnectionStatusUpdates()
        }
        manager.delegate = nil
        stateLock.withLock {
            isConnected = false
        }
    }

    func startMotionUpdates() {
        let authStatus = CMHeadphoneMotionManager.authorizationStatus()
        if authStatus == .denied || authStatus == .restricted {
            let handler = stateLock.withLock { onPermissionDenied }
            handler?()
            return
        }

        guard manager.isDeviceMotionAvailable else {
            let handler = stateLock.withLock { onUnavailable }
            handler?()
            return
        }

        stateLock.withLock {
            isTrackingMotion = true
            startingPose = nil
            steadyLookAwayStartTimestamp = nil
            classifier.recenter()
        }

        if !manager.isDeviceMotionActive {
            manager.startDeviceMotionUpdates(to: motionQueue) { [weak self] motion, error in
                self?.handleDeviceMotion(motion, error: error)
            }
        }
    }

    func stopMotionUpdates() {
        stateLock.withLock {
            isTrackingMotion = false
            startingPose = nil
            steadyLookAwayStartTimestamp = nil
            classifier.reset()
        }
        if manager.isDeviceMotionActive {
            manager.stopDeviceMotionUpdates()
        }
    }

    func stopAll() {
        stopMotionUpdates()
        stopConnectionMonitoring()
    }

    func resetBaseline() {
        stateLock.withLock {
            startingPose = nil
            steadyLookAwayStartTimestamp = nil
            classifier.reset()
        }
    }

    func recenter() {
        stateLock.withLock {
            startingPose = nil
            steadyLookAwayStartTimestamp = nil
            classifier.recenter()
        }
    }

    func startGuidedCalibration() {
        stateLock.withLock {
            startingPose = nil
            steadyLookAwayStartTimestamp = nil
            classifier.startGuidedCalibration()
        }
    }

    func cancelGuidedCalibration() {
        stateLock.withLock {
            classifier.cancelGuidedCalibration()
        }
    }

    func setCustomCalibration(_ calibration: PersonalHeadCalibration?) {
        stateLock.withLock {
            classifier.customCalibration = calibration
        }
    }

    func setPaused(_ paused: Bool) {
        stateLock.withLock {
            isPaused = paused
            startingPose = nil
            steadyLookAwayStartTimestamp = nil
            classifier.recenter()
        }
    }

    func setSensitivity(_ sensitivity: HeadGestureSensitivity) {
        stateLock.withLock {
            classifier.sensitivity = sensitivity
        }
    }

    // MARK: - CMHeadphoneMotionManagerDelegate

    func headphoneMotionManagerDidConnect(_ manager: CMHeadphoneMotionManager) {
        let handler: (@Sendable (Bool) -> Void)? = stateLock.withLock {
            isConnected = true
            startingPose = nil
            steadyLookAwayStartTimestamp = nil
            classifier.reset()
            return onConnectionChanged
        }
        handler?(true)
    }

    func headphoneMotionManagerDidDisconnect(_ manager: CMHeadphoneMotionManager) {
        let handler: (@Sendable (Bool) -> Void)? = stateLock.withLock {
            isConnected = false
            startingPose = nil
            steadyLookAwayStartTimestamp = nil
            classifier.reset()
            return onConnectionChanged
        }
        handler?(false)
    }

    // MARK: - Sample Processing

    private func handleDeviceMotion(_ motion: CMDeviceMotion?, error: Error?) {
        if let error {
            let authStatus = CMHeadphoneMotionManager.authorizationStatus()
            if authStatus == .denied || authStatus == .restricted || (error as NSError).code == 109 {
                let handler = stateLock.withLock { onPermissionDenied }
                handler?()
            }
            return
        }

        guard let motion else { return }

        let connectionNotify: (@Sendable (Bool) -> Void)? = stateLock.withLock {
            if !isConnected {
                isConnected = true
                return onConnectionChanged
            }
            return nil
        }
        connectionNotify?(true)

        let result: (output: HeadGestureClassifierOutput, handler: (@Sendable (HeadGestureClassifierOutput) -> Void)?)? = stateLock.withLock {
            guard isTrackingMotion, !isPaused else { return nil }

            if startingPose == nil {
                startingPose = motion.attitude.copy() as? CMAttitude
            }
            guard let reference = startingPose else { return nil }

            let relative = UnifiedHeadPoseService.relativeAngles(current: motion.attitude, reference: reference)
            // Gyro phase-lead pitch assist (+X is right ear; chin-down is negative for both pitch & rotationRate.x).
            let pitchAssist = max(-0.05, min(0.05, motion.rotationRate.x * 0.025))
            let assistedPitch = relative.pitch + pitchAssist
            let timestamp = (motion.timestamp.isFinite && motion.timestamp >= 0)
                ? motion.timestamp
                : ProcessInfo.processInfo.systemUptime

            let sample = HeadPoseSample(
                timestamp: timestamp,
                yaw: relative.yaw,
                pitch: assistedPitch,
                confidence: 1.0,
                boundingArea: 1.0
            )
            let output = classifier.process(sample)

            // If user turns and holds a new posture (e.g. rotating while holding iPhone) for >= 2s, re-center reference.
            if output.calibrationStep == .idle && output.status == .pausedLookingAway {
                let rate = motion.rotationRate
                let isSteady = abs(rate.x) < 0.25 && abs(rate.y) < 0.25 && abs(rate.z) < 0.25
                if isSteady {
                    if let start = steadyLookAwayStartTimestamp {
                        if timestamp - start >= 2.0 {
                            startingPose = motion.attitude.copy() as? CMAttitude
                            steadyLookAwayStartTimestamp = nil
                            classifier.recenter()
                        }
                    } else {
                        steadyLookAwayStartTimestamp = timestamp
                    }
                } else {
                    steadyLookAwayStartTimestamp = nil
                }
            } else {
                steadyLookAwayStartTimestamp = nil
            }

            return (output, onOutput)
        }

        if let result {
            result.handler?(result.output)
        }
    }
}

// MARK: - Front-Camera AVFoundation & Vision Landmarks Worker

private struct UncheckedSessionBox: @unchecked Sendable {
    let session: AVCaptureSession?
}

private final class CameraCaptureWorker: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let sessionQueue = DispatchQueue(label: "com.slipeme.ios.headpose.session", qos: .userInitiated)
    private let videoQueue = DispatchQueue(label: "com.slipeme.ios.headpose.video", qos: .userInitiated)
    private let stateLock = NSLock()

    private var captureSession: AVCaptureSession?
    private var classifier: HeadGestureClassifier
    private var isActive = false
    private var isPaused = false

    private var onOutput: (@Sendable (HeadGestureClassifierOutput, FaceMappingSnapshot?) -> Void)?
    private var onSessionChanged: (@Sendable (UncheckedSessionBox) -> Void)?
    private var onUnavailable: (@Sendable () -> Void)?

    init(sensitivity: HeadGestureSensitivity, customCalibration: PersonalHeadCalibration? = nil) {
        self.classifier = HeadGestureClassifier(sensitivity: sensitivity, customCalibration: customCalibration)
        super.init()
    }

    func setCallbacks(
        onOutput: @escaping @Sendable (HeadGestureClassifierOutput, FaceMappingSnapshot?) -> Void,
        onSessionChanged: @escaping @Sendable (UncheckedSessionBox) -> Void,
        onUnavailable: @escaping @Sendable () -> Void
    ) {
        stateLock.withLock {
            self.onOutput = onOutput
            self.onSessionChanged = onSessionChanged
            self.onUnavailable = onUnavailable
        }
    }

    func start() {
        stateLock.withLock {
            isActive = true
            classifier.recenter()
        }

        sessionQueue.async { [weak self] in
            guard let self else { return }
            let stillActive = self.stateLock.withLock { self.isActive }
            guard stillActive else { return }
            self.configureAndStartSessionOnSessionQueue()
        }
    }

    func stop() {
        stateLock.withLock {
            isActive = false
            classifier.reset()
        }

        sessionQueue.async { [weak self] in
            guard let self else { return }
            guard let session = self.captureSession else { return }
            if session.isRunning {
                session.stopRunning()
            }
            for input in session.inputs {
                session.removeInput(input)
            }
            for output in session.outputs {
                session.removeOutput(output)
            }
            self.captureSession = nil
            let sessionCallback = self.stateLock.withLock { self.onSessionChanged }
            sessionCallback?(UncheckedSessionBox(session: nil))
        }
    }

    func resetClassifier() {
        stateLock.withLock {
            classifier.reset()
        }
    }

    func recenter() {
        stateLock.withLock {
            classifier.recenter()
        }
    }

    func startGuidedCalibration() {
        stateLock.withLock {
            classifier.startGuidedCalibration()
        }
    }

    func cancelGuidedCalibration() {
        stateLock.withLock {
            classifier.cancelGuidedCalibration()
        }
    }

    func setCustomCalibration(_ calibration: PersonalHeadCalibration?) {
        stateLock.withLock {
            classifier.customCalibration = calibration
        }
    }

    func setPaused(_ paused: Bool) {
        stateLock.withLock {
            isPaused = paused
            classifier.recenter()
        }
    }

    func setSensitivity(_ sensitivity: HeadGestureSensitivity) {
        stateLock.withLock {
            classifier.sensitivity = sensitivity
        }
    }

    // MARK: - AVCaptureVideoDataOutputSampleBufferDelegate

    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        let shouldProcess = stateLock.withLock { isActive && !isPaused }
        guard shouldProcess else { return }
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }

        let pts = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
        let timestamp = (pts.isFinite && pts >= 0) ? pts : ProcessInfo.processInfo.systemUptime

        let request = VNDetectFaceLandmarksRequest()
        request.revision = VNDetectFaceLandmarksRequestRevision3
        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .upMirrored, options: [:])

        do {
            try handler.perform([request])
        } catch {
            return
        }

        var primaryOverlay: (box: CGRect, leftEye: CGPoint, rightEye: CGPoint, noseTip: CGPoint)?
        var primaryArea: Double = -1

        let samples: [HeadPoseSample] = (request.results ?? []).compactMap { face in
            guard let parsed = Self.cameraFaceAnalysis(for: face) else {
                return nil
            }
            let area = Double(face.boundingBox.width * face.boundingBox.height)
            if area > primaryArea, let geometry = parsed.geometry {
                primaryArea = area
                primaryOverlay = geometry
            }
            return HeadPoseSample(
                timestamp: timestamp,
                yaw: parsed.yaw,
                pitch: parsed.pitch,
                confidence: face.confidence,
                boundingArea: area
            )
        }

        let result: (output: HeadGestureClassifierOutput, overlay: FaceMappingSnapshot?, handler: (@Sendable (HeadGestureClassifierOutput, FaceMappingSnapshot?) -> Void)?)? = stateLock.withLock {
            guard isActive, !isPaused else { return nil }
            let output = classifier.process(samples: samples, at: timestamp)
            let snapshot: FaceMappingSnapshot?
            if let primaryOverlay {
                snapshot = FaceMappingSnapshot(
                    faceBox: primaryOverlay.box,
                    leftEye: primaryOverlay.leftEye,
                    rightEye: primaryOverlay.rightEye,
                    noseTip: primaryOverlay.noseTip,
                    dyaw: output.dyaw,
                    dpitch: output.dpitch,
                    nodProgress: output.nodProgress
                )
            } else {
                snapshot = nil
            }
            return (output, snapshot, onOutput)
        }

        if let result {
            result.handler?(result.output, result.overlay)
        }
    }

    // MARK: - Session Configuration

    private func configureAndStartSessionOnSessionQueue() {
        if let existing = captureSession {
            if !existing.isRunning {
                existing.startRunning()
            }
            let sessionCallback = stateLock.withLock { onSessionChanged }
            sessionCallback?(UncheckedSessionBox(session: existing))
            return
        }

        guard let camera = selectFrontCameraDevice() else {
            notifyUnavailable()
            return
        }

        let session = AVCaptureSession()
        session.beginConfiguration()

        if session.canSetSessionPreset(.vga640x480) {
            session.sessionPreset = .vga640x480
        } else if session.canSetSessionPreset(.medium) {
            session.sessionPreset = .medium
        }

        do {
            let input = try AVCaptureDeviceInput(device: camera)
            guard session.canAddInput(input) else {
                session.commitConfiguration()
                notifyUnavailable()
                return
            }
            session.addInput(input)
        } catch {
            session.commitConfiguration()
            notifyUnavailable()
            return
        }

        let videoOutput = AVCaptureVideoDataOutput()
        videoOutput.alwaysDiscardsLateVideoFrames = true
        videoOutput.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ]
        videoOutput.setSampleBufferDelegate(self, queue: videoQueue)

        guard session.canAddOutput(videoOutput) else {
            session.commitConfiguration()
            notifyUnavailable()
            return
        }
        session.addOutput(videoOutput)

        if let connection = videoOutput.connection(with: .video),
           connection.isVideoRotationAngleSupported(90) {
            connection.videoRotationAngle = 90
        }

        session.commitConfiguration()

        let stillActive = stateLock.withLock { isActive }
        guard stillActive else { return }

        captureSession = session
        session.startRunning()
        let sessionCallback = stateLock.withLock { onSessionChanged }
        sessionCallback?(UncheckedSessionBox(session: session))
    }

    private func notifyUnavailable() {
        let handler = stateLock.withLock { () -> (@Sendable () -> Void)? in
            isActive = false
            return onUnavailable
        }
        handler?()
    }

    private func selectFrontCameraDevice() -> AVCaptureDevice? {
        #if os(iOS)
        let deviceTypes: [AVCaptureDevice.DeviceType] = [.builtInTrueDepthCamera, .builtInWideAngleCamera]
        #else
        let deviceTypes: [AVCaptureDevice.DeviceType] = [.builtInWideAngleCamera]
        #endif
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: deviceTypes,
            mediaType: .video,
            position: .front
        )
        if let wide = discovery.devices.first(where: { $0.deviceType == .builtInWideAngleCamera }) {
            return wide
        }
        return discovery.devices.first
            ?? AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front)
            ?? AVCaptureDevice.default(for: .video)
    }

    /// Computes continuous landmark-based `(yaw, pitch)` plus normalized SwiftUI top-left overlay points (`0...1`).
    private static func cameraFaceAnalysis(
        for face: VNFaceObservation
    ) -> (yaw: Double, pitch: Double, geometry: (box: CGRect, leftEye: CGPoint, rightEye: CGPoint, noseTip: CGPoint)?)? {
        let visionYaw = face.yaw?.doubleValue
        let visionPitch = face.pitch?.doubleValue

        let box = face.boundingBox
        let swiftUIBox = CGRect(
            x: Double(box.minX),
            y: 1.0 - Double(box.maxY),
            width: Double(box.width),
            height: Double(box.height)
        )

        guard let landmarks = face.landmarks,
              let leftEye = landmarks.leftEye,
              let rightEye = landmarks.rightEye,
              let nose = landmarks.nose ?? landmarks.noseCrest else {
            guard let visionYaw, let visionPitch else { return nil }
            return (visionYaw, -visionPitch, nil)
        }

        let leftPoints = leftEye.normalizedPoints
        let rightPoints = rightEye.normalizedPoints
        let nosePoints = nose.normalizedPoints
        guard !leftPoints.isEmpty, !rightPoints.isEmpty, !nosePoints.isEmpty else {
            guard let visionYaw, let visionPitch else { return nil }
            return (visionYaw, -visionPitch, nil)
        }

        func visionImagePoint(of points: [CGPoint]) -> CGPoint {
            let avgX = points.reduce(0.0) { $0 + Double($1.x) } / Double(points.count)
            let avgY = points.reduce(0.0) { $0 + Double($1.y) } / Double(points.count)
            return CGPoint(
                x: Double(box.minX) + avgX * Double(box.width),
                y: Double(box.minY) + avgY * Double(box.height)
            )
        }

        let leftEyeVision = visionImagePoint(of: leftPoints)
        let rightEyeVision = visionImagePoint(of: rightPoints)
        let noseVision = visionImagePoint(of: nosePoints)

        let ipd = max(0.03, hypot(rightEyeVision.x - leftEyeVision.x, rightEyeVision.y - leftEyeVision.y))
        let eyeMidX = (leftEyeVision.x + rightEyeVision.x) * 0.5
        let eyeMidY = (leftEyeVision.y + rightEyeVision.y) * 0.5

        let landmarkYaw = ((noseVision.x - eyeMidX) / ipd) * 1.40

        let anchorY = (noseVision.y * 0.65) + (eyeMidY * 0.35)
        let imageSpacePitch = (anchorY / ipd) * 0.65
        let fusedPitch: Double
        if let visionPitch {
            fusedPitch = (imageSpacePitch * 0.75) + (-visionPitch * 0.25)
        } else {
            fusedPitch = imageSpacePitch
        }

        let swiftUILeftEye = CGPoint(x: leftEyeVision.x, y: 1.0 - leftEyeVision.y)
        let swiftUIRightEye = CGPoint(x: rightEyeVision.x, y: 1.0 - rightEyeVision.y)
        let swiftUINose = CGPoint(x: noseVision.x, y: 1.0 - noseVision.y)

        return (
            yaw: landmarkYaw,
            pitch: fusedPitch,
            geometry: (swiftUIBox, swiftUILeftEye, swiftUIRightEye, swiftUINose)
        )
    }
}
