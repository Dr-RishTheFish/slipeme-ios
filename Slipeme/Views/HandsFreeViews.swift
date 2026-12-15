import AVFoundation
import SwiftUI
import UIKit

struct HandsFreeToolbarControl: View {
    var headPoseService: UnifiedHeadPoseService
    @Binding var sourceModeRaw: String
    @Binding var sensitivityRaw: String
    @Binding var invertMapping: Bool

    @State private var showPopover = false
    @State private var showConsent = false
    @State private var calibrateOnStart = false

    private let readyBlue = Color(red: 0.20, green: 0.56, blue: 0.98)
    private let activeEmerald = Color(red: 0.15, green: 0.68, blue: 0.43)
    private let warningAmber = Color(red: 0.88, green: 0.60, blue: 0.15)
    private let errorCoral = Color(red: 0.90, green: 0.29, blue: 0.27)

    private var selectedSourceMode: HandsFreeSourceMode {
        HandsFreeSourceMode(rawValue: sourceModeRaw) ?? .auto
    }

    private var sourceModeBinding: Binding<HandsFreeSourceMode> {
        Binding(
            get: { selectedSourceMode },
            set: {
                sourceModeRaw = $0.rawValue
                headPoseService.setSourceMode($0)
            }
        )
    }

    private var selectedSensitivity: HeadGestureSensitivity {
        HeadGestureSensitivity(rawValue: sensitivityRaw) ?? .balanced
    }

    private var sensitivityBinding: Binding<HeadGestureSensitivity> {
        Binding(
            get: { selectedSensitivity },
            set: {
                sensitivityRaw = $0.rawValue
                headPoseService.sensitivity = $0
            }
        )
    }

    var body: some View {
        HStack(spacing: 0) {
            Button {
                if headPoseService.isEnabled {
                    headPoseService.stop()
                } else {
                    calibrateOnStart = false
                    showConsent = true
                }
            } label: {
                HStack(spacing: 5) {
                    Circle()
                        .fill(statusDotColor)
                        .frame(width: 7, height: 7)
                        .overlay {
                            if isActivelyTracking {
                                Circle()
                                    .stroke(statusDotColor.opacity(0.35), lineWidth: 2.5)
                                    .frame(width: 11, height: 11)
                            }
                        }

                    Image(systemName: pillSourceSymbol)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(sourceIconColor)

                    if headPoseService.isEnabled {
                        Text(headPoseService.activeSource == .airPods ? "AirPods" : "Head")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    }
                }
                .padding(.leading, 10)
                .padding(.trailing, 7)
                .padding(.vertical, 7)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Rectangle()
                .fill(Color.primary.opacity(0.10))
                .frame(width: 1, height: 15)

            Button {
                showPopover.toggle()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 6)
                    .padding(.trailing, 9)
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showPopover, arrowEdge: .top) {
                settingsPopover
                    .presentationCompactAdaptation(.popover)
            }
        }
        .background(
            headPoseService.isEnabled ? AnyShapeStyle(Color.primary.opacity(0.06)) : AnyShapeStyle(.regularMaterial),
            in: Capsule()
        )
        .overlay {
            Capsule()
                .strokeBorder(pillBorderColor, lineWidth: 1)
        }
        .alert("Enable Hands-Free?", isPresented: $showConsent) {
            Button("Cancel", role: .cancel) {}
            Button("I agree") {
                if calibrateOnStart {
                    headPoseService.startGuidedCalibration()
                } else {
                    headPoseService.setEnabled(true)
                }
            }
        } message: {
            Text("Slipeme uses camera face landmarks or AirPods motion on this device to recognize nods and shakes until you turn Hands-Free off. Auto can switch to the camera. Keep others out of view. No video or raw samples are saved or shared. Calibration saves thresholds and a date until reset or replaced. Review the queue before confirming.")
        }
    }

    private var pillSourceSymbol: String {
        if headPoseService.isEnabled && headPoseService.activeSource != .none {
            return headPoseService.activeSource.symbolName
        }
        if headPoseService.isAirPodsConnected || selectedSourceMode != .cameraOnly {
            return "airpodspro"
        }
        return "camera"
    }

    private var settingsPopover: some View {
        VStack(alignment: .leading, spacing: 13) {
            Link("Privacy, use & license ↗", destination: URL(string: "https://github.com/Dr-RishTheFish/slipeme-ios/blob/main/PRIVACY.md")!)
                .font(.caption)
            HStack {
                Text("Hands-Free Controls")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text(popoverStateText)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(popoverStateColor)
            }

            VStack(alignment: .leading, spacing: 7) {
                Text("Tracking Source")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)

                Picker("Tracking Source", selection: sourceModeBinding) {
                    ForEach(HandsFreeSourceMode.allCases) { mode in
                        Text(mode.shortTitle).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                HStack(spacing: 5) {
                    Image(systemName: sourceStatusSymbol)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(sourceStatusColor)
                    Text(sourceStatusLine)
                        .font(.caption2)
                        .foregroundStyle(sourceStatusColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 7) {
                Text("Sensitivity")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)

                Picker("Sensitivity", selection: sensitivityBinding) {
                    ForEach(HeadGestureSensitivity.allCases) { preset in
                        Text(preset.title).tag(preset)
                    }
                }
                .pickerStyle(.segmented)

                Text(sensitivitySubtitle(for: selectedSensitivity))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Calibration")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(headPoseService.activeCalibration != nil ? "Personal profile active" : "Using preset defaults")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(headPoseService.activeCalibration != nil ? AnyShapeStyle(readyBlue) : AnyShapeStyle(.tertiary))
                }

                HStack(spacing: 8) {
                    Button {
                        showPopover = false
                        if headPoseService.isEnabled {
                            headPoseService.startGuidedCalibration()
                        } else {
                            calibrateOnStart = true
                            showConsent = true
                        }
                    } label: {
                        Label("Calibrate…", systemImage: "scope")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

                    Button("Recenter") {
                        headPoseService.recenterPose()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(!headPoseService.isEnabled || headPoseService.isPaused)

                    if headPoseService.activeCalibration != nil {
                        Button("Reset") {
                            headPoseService.resetCalibration()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Toggle("Invert Mapping", isOn: $invertMapping)
                    .font(.subheadline)

                Text(invertMapping ? "Double-Nod keeps · Shake removes" : "Double-Nod removes · Shake keeps")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            if headPoseService.status == .permissionDenied {
                Divider()

                let isAirPodsMode = headPoseService.activeSource == .airPods || selectedSourceMode == .airPodsOnly
                VStack(alignment: .leading, spacing: 8) {
                    Label(
                        isAirPodsMode ? "Motion access denied" : "Camera access denied",
                        systemImage: "exclamationmark.triangle.fill"
                    )
                    .font(.caption.weight(.medium))
                    .foregroundStyle(errorCoral)

                    Text(
                        isAirPodsMode
                            ? "Allow Motion & Fitness access for Slipeme in iOS Settings."
                            : "Allow Camera access for Slipeme in iOS Settings."
                    )
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            } else if headPoseService.status == .cameraUnavailable {
                Divider()

                let isAirPodsMode = headPoseService.activeSource == .airPods || selectedSourceMode == .airPodsOnly
                Label(
                    isAirPodsMode ? "Headphone motion unavailable on this device" : "Front camera unavailable",
                    systemImage: isAirPodsMode ? "airpodspro" : "video.slash"
                )
                .font(.caption)
                .foregroundStyle(errorCoral)
            }
        }
        .padding(16)
        .frame(width: 296)
    }

    private var sourceStatusSymbol: String {
        if headPoseService.activeSource != .none {
            return headPoseService.activeSource.symbolName
        }
        return selectedSourceMode == .cameraOnly ? "camera" : "airpodspro"
    }

    private var sourceStatusColor: Color {
        if headPoseService.activeSource == .airPods && headPoseService.isAirPodsConnected && !headPoseService.isPaused {
            return activeEmerald
        }
        return .secondary
    }

    private var sourceStatusLine: String {
        if headPoseService.isEnabled {
            switch headPoseService.activeSource {
            case .airPods:
                if headPoseService.isAirPodsConnected {
                    return headPoseService.isPaused ? "AirPods Connected · Paused" : "AirPods Connected · Gyro Active"
                }
                return "Connect Spatial AirPods"
            case .camera:
                if selectedSourceMode == .auto {
                    return "Using Front Camera · Connect AirPods for gyro"
                }
                return "Using Front Camera"
            case .none:
                break
            }
        }

        switch selectedSourceMode {
        case .auto:
            return headPoseService.isAirPodsConnected
                ? "AirPods Connected · Gyro ready"
                : "Auto · Uses AirPods when connected, else Camera"
        case .airPodsOnly:
            return headPoseService.isAirPodsConnected
                ? "AirPods Connected · Gyro ready"
                : "Connect Spatial AirPods"
        case .cameraOnly:
            return "Uses Front Camera"
        }
    }

    private var sourceIconColor: Color {
        guard headPoseService.isEnabled else { return .secondary }
        switch headPoseService.status {
        case .tracking where !headPoseService.isPaused:
            return .primary
        case .permissionDenied, .cameraUnavailable:
            return errorCoral
        default:
            return .secondary
        }
    }

    private var popoverStateText: String {
        guard headPoseService.isEnabled else { return "Off" }
        switch headPoseService.status {
        case .permissionDenied:
            return "No Access"
        case .cameraUnavailable:
            return "Unavailable"
        default:
            return headPoseService.isPaused ? "Paused" : "On"
        }
    }

    private var popoverStateColor: Color {
        guard headPoseService.isEnabled else { return .secondary }
        switch headPoseService.status {
        case .permissionDenied, .cameraUnavailable:
            return errorCoral
        default:
            return headPoseService.isPaused ? warningAmber : readyBlue
        }
    }

    private var isActivelyTracking: Bool {
        guard headPoseService.isEnabled, !headPoseService.isPaused else { return false }
        if case .tracking = headPoseService.status {
            return true
        }
        return false
    }

    private var statusDotColor: Color {
        guard headPoseService.isEnabled else {
            return .secondary.opacity(0.45)
        }
        if headPoseService.nodProgress == 1 {
            return errorCoral
        }
        switch headPoseService.status {
        case .tracking:
            if headPoseService.isPaused {
                return warningAmber
            }
            return headPoseService.isReadyForGesture ? readyBlue : warningAmber
        case .calibrating, .pausedLookingAway, .noFace, .inactive:
            return warningAmber
        case .permissionDenied, .cameraUnavailable:
            return errorCoral
        }
    }

    private var pillBorderColor: Color {
        guard headPoseService.isEnabled else {
            return Color.primary.opacity(0.10)
        }
        if headPoseService.nodProgress == 1 {
            return errorCoral.opacity(0.40)
        }
        switch headPoseService.status {
        case .tracking where !headPoseService.isPaused:
            return headPoseService.isReadyForGesture ? readyBlue.opacity(0.35) : warningAmber.opacity(0.32)
        case .permissionDenied, .cameraUnavailable:
            return errorCoral.opacity(0.32)
        default:
            return Color.primary.opacity(0.16)
        }
    }

    private func sensitivitySubtitle(for sensitivity: HeadGestureSensitivity) -> String {
        switch sensitivity {
        case .responsive:
            return "Subtle double-nod (~4.5°) · ~8° shake"
        case .balanced:
            return "Natural double-nod (~6°) · ~11° shake"
        case .deliberate:
            return "Intentional double-nod (~8°) · ~14° shake"
        }
    }
}

struct HandsFreeDeckBanner: View {
    let status: HeadPoseStatus
    let liveTilt: CGPoint
    let invertMapping: Bool
    let isPaused: Bool
    var activeSource: ActiveTrackingSource = .none
    var nodProgress: Int = 0
    var isReadyForGesture: Bool = false
    var onCalibrate: (() -> Void)? = nil

    @Environment(UnifiedHeadPoseService.self) private var envHeadPoseService: UnifiedHeadPoseService?

    private let readyBlue = Color(red: 0.20, green: 0.56, blue: 0.98)
    private let activeEmerald = Color(red: 0.15, green: 0.68, blue: 0.43)
    private let warningAmber = Color(red: 0.88, green: 0.60, blue: 0.15)
    private let errorCoral = Color(red: 0.90, green: 0.29, blue: 0.27)

    private var resolvedSource: ActiveTrackingSource {
        activeSource != .none ? activeSource : (envHeadPoseService?.activeSource ?? .none)
    }

    private var resolvedNodProgress: Int {
        nodProgress > 0 ? nodProgress : (envHeadPoseService?.nodProgress ?? 0)
    }

    private var resolvedIsReady: Bool {
        isReadyForGesture || (envHeadPoseService?.isReadyForGesture ?? false)
    }

    private var promptText: String {
        if invertMapping {
            return "Double-Nod Keep · Shake Remove"
        }
        return "Double-Nod Yes · Shake No"
    }

    private var clampedTiltOffset: CGSize {
        let maxRadius: CGFloat = 5.5
        let clampedX = max(-1.0, min(1.0, liveTilt.x))
        let clampedY = max(-1.0, min(1.0, liveTilt.y))
        return CGSize(width: clampedX * maxRadius, height: -clampedY * maxRadius)
    }

    private var inlineStatus: (text: String, color: Color)? {
        let isAirPods = resolvedSource == .airPods
        switch status {
        case .calibrating:
            return ("Centering pose…", warningAmber)
        case .pausedLookingAway:
            return ("Paused — looking away", warningAmber)
        case .noFace:
            return (isAirPods ? "Connect Spatial AirPods" : "No face detected", warningAmber)
        case .permissionDenied:
            return (
                isAirPods
                    ? "Motion permission denied in Settings"
                    : "Camera permission denied in Settings",
                errorCoral
            )
        case .cameraUnavailable:
            return (isAirPods ? "Headphone motion unavailable" : "Camera unavailable", errorCoral)
        case .tracking, .inactive:
            return isPaused ? ("Paused", .secondary) : nil
        }
    }

    private var dotColor: Color {
        if resolvedNodProgress == 1 {
            return errorCoral
        }
        switch status {
        case .tracking where !isPaused:
            return resolvedIsReady ? readyBlue : warningAmber
        case .permissionDenied, .cameraUnavailable:
            return errorCoral
        case .calibrating, .pausedLookingAway, .noFace, .inactive, .tracking:
            return warningAmber
        }
    }

    var body: some View {
        VStack(spacing: 3) {
            HStack(spacing: 7) {
                ZStack {
                    Circle()
                        .fill(Color.primary.opacity(0.05))
                        .frame(width: 18, height: 18)
                        .overlay {
                            Circle()
                                .strokeBorder(
                                    resolvedNodProgress == 1 ? errorCoral.opacity(0.85) : Color.primary.opacity(0.14),
                                    lineWidth: resolvedNodProgress == 1 ? 1.75 : 1
                                )
                                .scaleEffect(resolvedNodProgress == 1 ? 1.24 : 1.0)
                                .animation(.spring(response: 0.24, dampingFraction: 0.65), value: resolvedNodProgress)
                        }

                    Circle()
                        .fill(Color.primary.opacity(0.18))
                        .frame(width: 2.5, height: 2.5)

                    Circle()
                        .fill(dotColor)
                        .frame(width: 6, height: 6)
                        .offset(clampedTiltOffset)
                        .animation(.interpolatingSpring(stiffness: 260, damping: 24), value: liveTilt)
                }

                if resolvedSource != .none {
                    HStack(spacing: 3) {
                        Image(systemName: resolvedSource.symbolName)
                            .font(.system(size: 9, weight: .semibold))
                        Text(resolvedSource.label)
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(resolvedSource == .airPods ? activeEmerald : .secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        resolvedSource == .airPods ? activeEmerald.opacity(0.12) : Color.primary.opacity(0.06),
                        in: Capsule()
                    )
                }

                Text(promptText)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.primary.opacity(0.85))
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)

                Button {
                    if let onCalibrate {
                        onCalibrate()
                    } else {
                        envHeadPoseService?.startGuidedCalibration()
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "scope")
                            .font(.system(size: 9, weight: .semibold))
                        Text("Calibrate")
                            .font(.system(size: 10, weight: .medium))
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2.5)
                    .background(Color.primary.opacity(0.06), in: Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(.regularMaterial, in: Capsule())
            .overlay {
                Capsule()
                    .strokeBorder(Color.primary.opacity(0.09), lineWidth: 1)
            }

            Group {
                if let inlineStatus {
                    Text(inlineStatus.text)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(inlineStatus.color)
                } else if resolvedNodProgress == 1 {
                    Text("Nod 1/2 — dip once more to confirm")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(errorCoral)
                } else if !resolvedIsReady, case .tracking = status, !isPaused {
                    Text("Wait…")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(warningAmber)
                } else if resolvedIsReady {
                    Text("Ready")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(readyBlue)
                } else {
                    Text(" ")
                        .font(.caption2)
                }
            }
            .frame(height: 14)
        }
    }
}

/// Compact portrait `3:4` (`96 × 128`) floating camera preview with live Vision landmark overlay.
struct CameraFaceMappingOverlayCard: View {
    var headPoseService: UnifiedHeadPoseService
    @State private var isCollapsed = false

    private let readyBlue = Color(red: 0.20, green: 0.56, blue: 0.98)
    private let warningAmber = Color(red: 0.88, green: 0.60, blue: 0.15)
    private let errorCoral = Color(red: 0.90, green: 0.29, blue: 0.27)

    private let previewWidth: CGFloat = 96
    private let previewHeight: CGFloat = 128

    private var accentColor: Color {
        if headPoseService.nodProgress == 1 {
            return errorCoral
        }
        switch headPoseService.status {
        case .tracking:
            return headPoseService.isReadyForGesture ? readyBlue : warningAmber
        case .calibrating, .pausedLookingAway, .noFace, .inactive:
            return warningAmber
        case .permissionDenied, .cameraUnavailable:
            return errorCoral
        }
    }

    private var badgeLabel: String {
        if headPoseService.nodProgress == 1 {
            return "NOD 1/2"
        }
        switch headPoseService.status {
        case .tracking:
            return headPoseService.isReadyForGesture ? "READY" : "WAIT…"
        case .calibrating:
            return "CENTER"
        case .pausedLookingAway:
            return "AWAY"
        case .noFace:
            return "NO FACE"
        default:
            return "CAMERA"
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if !isCollapsed {
                ZStack(alignment: .top) {
                    if let session = headPoseService.previewSession {
                        CameraPreviewLayerView(session: session)
                            .frame(width: previewWidth, height: previewHeight)
                            .clipped()
                    } else {
                        Rectangle()
                            .fill(Color.black.opacity(0.68))
                            .frame(width: previewWidth, height: previewHeight)
                            .overlay {
                                ProgressView()
                                    .controlSize(.small)
                                    .tint(.white)
                            }
                    }

                    if let mapping = headPoseService.faceMapping {
                        faceMappingCanvas(mapping)
                            .frame(width: previewWidth, height: previewHeight)
                            .allowsHitTesting(false)
                    }

                    HStack(spacing: 4) {
                        HStack(spacing: 3) {
                            Circle()
                                .fill(accentColor)
                                .frame(width: 5, height: 5)
                            Text(badgeLabel)
                                .font(.system(size: 8, weight: .bold, design: .monospaced))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2.5)
                        .background(.black.opacity(0.58), in: Capsule())

                        Spacer(minLength: 2)

                        Button {
                            headPoseService.startGuidedCalibration()
                        } label: {
                            Image(systemName: "scope")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.92))
                                .padding(4)
                                .background(.black.opacity(0.55), in: Circle())
                        }
                        .buttonStyle(.plain)

                        Button {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                                isCollapsed = true
                            }
                        } label: {
                            Image(systemName: "eye.slash")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.92))
                                .padding(4)
                                .background(.black.opacity(0.55), in: Circle())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(5)
                }
                .frame(width: previewWidth, height: previewHeight)
            } else {
                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                        isCollapsed = false
                    }
                } label: {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(accentColor)
                            .frame(width: 6, height: 6)
                        Image(systemName: "video")
                            .font(.system(size: 10, weight: .semibold))
                        Text("Face Map")
                            .font(.caption2.weight(.medium))
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.plain)
            }
        }
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: isCollapsed ? 20 : 12, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: isCollapsed ? 20 : 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: isCollapsed ? 20 : 12, style: .continuous)
                .strokeBorder(accentColor.opacity(0.50), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.20), radius: 10, y: 4)
    }

    private func faceMappingCanvas(_ mapping: FaceMappingSnapshot) -> some View {
        Canvas { context, size in
            let rect = CGRect(
                x: mapping.faceBox.minX * size.width,
                y: mapping.faceBox.minY * size.height,
                width: mapping.faceBox.width * size.width,
                height: mapping.faceBox.height * size.height
            )
            let boxPath = RoundedRectangle(cornerRadius: 6, style: .continuous).path(in: rect)
            context.stroke(boxPath, with: .color(accentColor.opacity(0.85)), lineWidth: 1.5)

            let leftEyePt = CGPoint(x: mapping.leftEye.x * size.width, y: mapping.leftEye.y * size.height)
            let rightEyePt = CGPoint(x: mapping.rightEye.x * size.width, y: mapping.rightEye.y * size.height)
            let eyeMidPt = CGPoint(x: (leftEyePt.x + rightEyePt.x) * 0.5, y: (leftEyePt.y + rightEyePt.y) * 0.5)
            let nosePt = CGPoint(x: mapping.noseTip.x * size.width, y: mapping.noseTip.y * size.height)

            var tLine = Path()
            tLine.move(to: leftEyePt)
            tLine.addLine(to: rightEyePt)
            tLine.move(to: eyeMidPt)
            tLine.addLine(to: nosePt)
            context.stroke(tLine, with: .color(.white.opacity(0.75)), lineWidth: 1.1)

            for eyePt in [leftEyePt, rightEyePt] {
                let dotRect = CGRect(x: eyePt.x - 2, y: eyePt.y - 2, width: 4, height: 4)
                context.fill(Path(ellipseIn: dotRect), with: .color(.white))
            }

            let noseRect = CGRect(x: nosePt.x - 3, y: nosePt.y - 3, width: 6, height: 6)
            context.fill(Path(ellipseIn: noseRect), with: .color(accentColor))
            context.stroke(Path(ellipseIn: noseRect), with: .color(.white), lineWidth: 1)
        }
    }
}

private struct CameraPreviewLayerView: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> PreviewLayerUIView {
        let view = PreviewLayerUIView()
        view.updateSession(session)
        return view
    }

    func updateUIView(_ uiView: PreviewLayerUIView, context: Context) {
        uiView.updateSession(session)
    }

    final class PreviewLayerUIView: UIView {
        override class var layerClass: AnyClass {
            AVCaptureVideoPreviewLayer.self
        }

        var previewLayer: AVCaptureVideoPreviewLayer {
            layer as! AVCaptureVideoPreviewLayer
        }

        override init(frame: CGRect) {
            super.init(frame: frame)
            previewLayer.videoGravity = .resizeAspect
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            configureMirroring()
        }

        func updateSession(_ session: AVCaptureSession) {
            if previewLayer.session !== session {
                previewLayer.session = session
            }
            configureMirroring()
        }

        private func configureMirroring() {
            guard let connection = previewLayer.connection else { return }
            if connection.isVideoMirroringSupported {
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = true
            }
        }
    }
}

/// Clean 3-step guided calibration card (`Neutral` -> `Nod` -> `Shake` -> `Completed`).
struct HandsFreeCalibrationCard: View {
    var headPoseService: UnifiedHeadPoseService

    private let readyBlue = Color(red: 0.20, green: 0.56, blue: 0.98)
    private let activeEmerald = Color(red: 0.15, green: 0.68, blue: 0.43)
    private let warningAmber = Color(red: 0.88, green: 0.60, blue: 0.15)
    private let errorCoral = Color(red: 0.90, green: 0.29, blue: 0.27)

    private var sourceLabel: String {
        if headPoseService.activeSource != .none {
            return headPoseService.activeSource.label
        }
        return headPoseService.sourceMode == .airPodsOnly ? "AirPods" : "Camera"
    }

    private var sourceSymbol: String {
        if headPoseService.activeSource != .none {
            return headPoseService.activeSource.symbolName
        }
        return headPoseService.sourceMode == .airPodsOnly ? "airpodspro" : "camera"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Label("Guided Calibration", systemImage: "scope")
                    .font(.headline)

                Spacer()

                Label(sourceLabel, systemImage: sourceSymbol)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.primary.opacity(0.06), in: Capsule())

                Button("Cancel") {
                    headPoseService.cancelGuidedCalibration()
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            }

            Divider()

            stepContent

            if headPoseService.status == .noFace || headPoseService.status == .permissionDenied || headPoseService.status == .cameraUnavailable {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption2)
                    Text(statusHintText)
                        .font(.caption2.weight(.medium))
                }
                .foregroundStyle(headPoseService.status == .noFace ? warningAmber : errorCoral)
            }
        }
        .padding(18)
        .frame(maxWidth: 340)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.18), radius: 18, y: 8)
    }

    @ViewBuilder
    private var stepContent: some View {
        switch headPoseService.calibrationStep {
        case .idle:
            EmptyView()

        case .neutral(let progress):
            VStack(alignment: .leading, spacing: 10) {
                stepBadge(step: 1, title: "Hold still looking comfortably forward")
                ProgressView(value: min(1.0, max(0.0, progress)))
                    .tint(readyBlue)
                Text("Centering your resting head pose…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

        case .nod(let progress, let peakAmplitude):
            let dipStrength = min(1.0, max(0.0, peakAmplitude / 0.14))
            let nodPrompt = progress >= 0.5
                ? "1 of 2 nods detected — dip once more!"
                : "Nod comfortably down & back up twice (0/2)"
            VStack(alignment: .leading, spacing: 10) {
                stepBadge(step: 2, title: nodPrompt)
                ProgressView(value: min(1.0, max(0.0, progress)))
                    .tint(readyBlue)
                HStack(spacing: 8) {
                    Text("Nod peak")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(Color.primary.opacity(0.08))
                            Capsule()
                                .fill(activeEmerald)
                                .frame(width: max(6, proxy.size.width * dipStrength))
                        }
                    }
                    .frame(height: 6)
                }
            }

        case .shake(let progress, let peakSpan):
            let spanStrength = min(1.0, max(0.0, peakSpan / 0.36))
            let shakePrompt = progress >= 0.8
                ? "Got it — centering…"
                : (progress >= 0.4
                    ? "Great! Now swing the other way"
                    : "Shake your head left & right once naturally")
            VStack(alignment: .leading, spacing: 10) {
                stepBadge(step: 3, title: shakePrompt)
                ProgressView(value: min(1.0, max(0.0, progress)))
                    .tint(readyBlue)
                HStack(spacing: 8) {
                    Text("Shake span")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(Color.primary.opacity(0.08))
                            Capsule()
                                .fill(readyBlue)
                                .frame(width: max(6, proxy.size.width * spanStrength))
                        }
                    }
                    .frame(height: 6)
                }
            }

        case .completed(let calibration):
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(activeEmerald)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Calibrated!")
                            .font(.subheadline.weight(.semibold))
                        Text("Saved personal thresholds for \(sourceLabel)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                HStack(spacing: 12) {
                    thresholdPill(label: "Nod", value: String(format: "%.3f rad", calibration.nodThreshold))
                    thresholdPill(label: "Shake", value: String(format: "%.3f rad", calibration.shakeThreshold))
                }

                HStack(spacing: 10) {
                    Button("Redo") {
                        headPoseService.startGuidedCalibration()
                    }
                    .buttonStyle(.bordered)

                    Button("Done") {
                        headPoseService.cancelGuidedCalibration()
                    }
                    .buttonStyle(.borderedProminent)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
        }
    }

    private func stepBadge(step: Int, title: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Step \(step)/3")
                .font(.caption.weight(.bold))
                .foregroundStyle(readyBlue)
            Text(title)
                .font(.subheadline.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func thresholdPill(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.tertiary)
            Text(value)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private var statusHintText: String {
        switch headPoseService.status {
        case .noFace:
            return headPoseService.activeSource == .airPods ? "Connect Spatial AirPods to continue" : "Center your face in front of the camera"
        case .permissionDenied:
            return "Permission denied — enable access in iOS Settings"
        case .cameraUnavailable:
            return headPoseService.activeSource == .airPods ? "AirPods motion unavailable" : "Front camera unavailable"
        default:
            return ""
        }
    }
}
