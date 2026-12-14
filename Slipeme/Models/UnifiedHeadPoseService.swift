import AVFoundation
import CoreGraphics
import CoreMotion
import Foundation
import Observation
import Vision

/// Unified Hands-Free head-gesture service supporting AirPods CoreMotion gyro with front-camera Vision fallback.
@MainActor
@Observable
public final class UnifiedHeadPoseService {
    public var isEnabled: Bool = false
    public var isPaused: Bool = false
    public var sourceMode: HandsFreeSourceMode = .auto {
        didSet {
            guard oldValue != sourceMode else { return }
            motionWorker.resetBaseline()
            cameraWorker.resetClassifier()
            if isEnabled {
                applyActiveSource()
            }
        }
    }
    public var activeSource: ActiveTrackingSource = .none
    public var isAirPodsConnected: Bool = false
    public var status: HeadPoseStatus = .inactive
    public var sensitivity: HeadGestureSensitivity = .balanced {
        didSet {
            motionWorker.setSensitivity(sensitivity)
            cameraWorker.setSensitivity(sensitivity)
        }
    }
    public var invertMapping: Bool = false
    public var liveTilt: CGPoint = .zero
    public var onGesture: ((HeadGestureEvent) -> Void)?

    public var isAirPodsAvailable: Bool {
        motionWorker.isAvailable
    }

    private let motionWorker: HeadphoneMotionWorker
    private let cameraWorker: CameraCaptureWorker
    private var cameraAuthorizationTask: Task<Void, Never>?

    public init() {
        self.motionWorker = HeadphoneMotionWorker(sensitivity: .balanced)
        self.cameraWorker = CameraCaptureWorker(sensitivity: .balanced)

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
            onOutput: { [weak self] output in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        self?.handleWorkerOutput(output, from: .camera)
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
            return (0, 0)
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
        isEnabled = false
        activeSource = .none
        isAirPodsConnected = false
        status = .inactive
        liveTilt = .zero
        motionWorker.stopAll()
        cameraWorker.stop()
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
            activeSource = .none
            status = .inactive
            liveTilt = .zero
        }
    }

    private func startAirPodsPipeline() {
        guard isEnabled, activeSource == .airPods else { return }

        switch CMHeadphoneMotionManager.authorizationStatus() {
        case .denied, .restricted:
            motionWorker.stopMotionUpdates()
            status = .permissionDenied
            liveTilt = .zero
            return
        case .notDetermined, .authorized:
            break
        @unknown default:
            motionWorker.stopMotionUpdates()
            status = .permissionDenied
            liveTilt = .zero
            return
        }

        guard motionWorker.isAvailable else {
            motionWorker.stopMotionUpdates()
            status = .cameraUnavailable
            liveTilt = .zero
            return
        }

        motionWorker.startConnectionMonitoring()
        motionWorker.setSensitivity(sensitivity)
        motionWorker.setPaused(isPaused)

        if isPaused {
            status = .inactive
            liveTilt = .zero
            return
        }

        if sourceMode == .airPodsOnly && !isAirPodsConnected {
            // Start updates so CoreMotion delivers initial samples once AirPods connect; display waiting status meanwhile.
            status = .noFace
            liveTilt = .zero
            motionWorker.startMotionUpdates()
            return
        }

        status = .calibrating
        liveTilt = .zero
        motionWorker.startMotionUpdates()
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
                }
            }

        case .denied, .restricted:
            status = .permissionDenied
            liveTilt = .zero

        @unknown default:
            status = .permissionDenied
            liveTilt = .zero
        }
    }

    private func startCameraWorker() {
        guard isEnabled, activeSource == .camera else { return }
        status = isPaused ? .inactive : .calibrating
        liveTilt = .zero
        cameraWorker.setSensitivity(sensitivity)
        cameraWorker.setPaused(isPaused)
        cameraWorker.start()
    }

    // MARK: - Worker Callbacks

    private func handleWorkerOutput(_ output: HeadGestureClassifierOutput, from source: ActiveTrackingSource) {
        guard isEnabled, !isPaused, activeSource == source else { return }
        if status == .permissionDenied || status == .cameraUnavailable {
            return
        }

        status = output.status
        switch output.status {
        case .tracking(let dx, let dy):
            let normalizationScale = 0.35
            liveTilt = CGPoint(
                x: max(-1.0, min(1.0, dx / normalizationScale)),
                y: max(-1.0, min(1.0, dy / normalizationScale))
            )
        default:
            liveTilt = .zero
        }

        if let event = output.event {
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
        status = .permissionDenied
        liveTilt = .zero
    }

    private func handleAirPodsUnavailable() {
        guard isEnabled, activeSource == .airPods else { return }
        status = .cameraUnavailable
        liveTilt = .zero
    }

    private func handleCameraUnavailable() {
        guard isEnabled, activeSource == .camera else { return }
        status = .cameraUnavailable
        liveTilt = .zero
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

    init(sensitivity: HeadGestureSensitivity) {
        self.classifier = HeadGestureClassifier(sensitivity: sensitivity)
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
            classifier.reset()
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

    func setPaused(_ paused: Bool) {
        stateLock.withLock {
            isPaused = paused
            startingPose = nil
            steadyLookAwayStartTimestamp = nil
            classifier.reset()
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
            classifier.reset()
            return onConnectionChanged
        }
        handler?(true)
    }

    func headphoneMotionManagerDidDisconnect(_ manager: CMHeadphoneMotionManager) {
        let handler: (@Sendable (Bool) -> Void)? = stateLock.withLock {
            isConnected = false
            startingPose = nil
            classifier.reset()
            return onConnectionChanged
        }
        handler?(false)
    }

    // MARK: - Sample Processing

    private func handleDeviceMotion(_ motion: CMDeviceMotion?, error: Error?) {
        if error != nil {
            let authStatus = CMHeadphoneMotionManager.authorizationStatus()
            if authStatus == .denied || authStatus == .restricted {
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
            let timestamp = (motion.timestamp.isFinite && motion.timestamp >= 0)
                ? motion.timestamp
                : ProcessInfo.processInfo.systemUptime

            let sample = HeadPoseSample(
                timestamp: timestamp,
                yaw: relative.yaw,
                pitch: relative.pitch,
                confidence: 1.0,
                boundingArea: 1.0
            )
            let output = classifier.process(sample)

            // If user turns and holds a new posture (e.g. rotating while holding iPhone) for >= 2s, re-center reference.
            if output.status == .pausedLookingAway {
                let rate = motion.rotationRate
                let isSteady = abs(rate.x) < 0.25 && abs(rate.y) < 0.25 && abs(rate.z) < 0.25
                if isSteady {
                    if let start = steadyLookAwayStartTimestamp {
                        if timestamp - start >= 2.0 {
                            startingPose = motion.attitude.copy() as? CMAttitude
                            steadyLookAwayStartTimestamp = nil
                            classifier.reset()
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

// MARK: - Front-Camera AVFoundation & Vision Worker

private final class CameraCaptureWorker: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let sessionQueue = DispatchQueue(label: "com.slipeme.ios.headpose.session", qos: .userInitiated)
    private let videoQueue = DispatchQueue(label: "com.slipeme.ios.headpose.video", qos: .userInitiated)
    private let stateLock = NSLock()

    private var captureSession: AVCaptureSession?
    private var classifier: HeadGestureClassifier
    private var isActive = false
    private var isPaused = false

    private var onOutput: (@Sendable (HeadGestureClassifierOutput) -> Void)?
    private var onUnavailable: (@Sendable () -> Void)?

    init(sensitivity: HeadGestureSensitivity) {
        self.classifier = HeadGestureClassifier(sensitivity: sensitivity)
        super.init()
    }

    func setCallbacks(
        onOutput: @escaping @Sendable (HeadGestureClassifierOutput) -> Void,
        onUnavailable: @escaping @Sendable () -> Void
    ) {
        stateLock.withLock {
            self.onOutput = onOutput
            self.onUnavailable = onUnavailable
        }
    }

    func start() {
        stateLock.withLock {
            isActive = true
            classifier.reset()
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
        }
    }

    func resetClassifier() {
        stateLock.withLock {
            classifier.reset()
        }
    }

    func setPaused(_ paused: Bool) {
        stateLock.withLock {
            isPaused = paused
            classifier.reset()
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

        let request = VNDetectFaceRectanglesRequest()
        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .upMirrored, options: [:])

        do {
            try handler.perform([request])
        } catch {
            return
        }

        let samples: [HeadPoseSample] = (request.results ?? []).compactMap { face in
            guard let yaw = face.yaw?.doubleValue,
                  let pitch = face.pitch?.doubleValue else {
                return nil
            }
            let area = Double(face.boundingBox.width * face.boundingBox.height)
            return HeadPoseSample(
                timestamp: timestamp,
                yaw: yaw,
                pitch: pitch,
                confidence: face.confidence,
                boundingArea: area
            )
        }

        let result: (output: HeadGestureClassifierOutput, handler: (@Sendable (HeadGestureClassifierOutput) -> Void)?)? = stateLock.withLock {
            guard isActive, !isPaused else { return nil }
            return (classifier.process(samples: samples, at: timestamp), onOutput)
        }

        if let result {
            result.handler?(result.output)
        }
    }

    // MARK: - Session Configuration

    private func configureAndStartSessionOnSessionQueue() {
        if let existing = captureSession {
            if !existing.isRunning {
                existing.startRunning()
            }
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
}
