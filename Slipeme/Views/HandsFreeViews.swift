import SwiftUI
import UIKit

struct HandsFreeToolbarControl: View {
    var headPoseService: UnifiedHeadPoseService
    @Binding var sourceModeRaw: String
    @Binding var sensitivityRaw: String
    @Binding var invertMapping: Bool

    @State private var showPopover = false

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
                headPoseService.setEnabled(!headPoseService.isEnabled)
            } label: {
                HStack(spacing: 5) {
                    Circle()
                        .fill(statusDotColor)
                        .frame(width: 7, height: 7)
                        .overlay {
                            if isActivelyTracking {
                                Circle()
                                    .stroke(activeEmerald.opacity(0.35), lineWidth: 2.5)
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
        VStack(alignment: .leading, spacing: 14) {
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

            VStack(alignment: .leading, spacing: 6) {
                Toggle("Invert Mapping", isOn: $invertMapping)
                    .font(.subheadline)

                Text(invertMapping ? "Nod Yes keeps · Shake No removes" : "Nod Yes removes · Shake No keeps")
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
        .frame(width: 288)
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
            return headPoseService.isPaused ? warningAmber : activeEmerald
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
        switch headPoseService.status {
        case .tracking:
            return headPoseService.isPaused ? warningAmber : activeEmerald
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
        switch headPoseService.status {
        case .tracking where !headPoseService.isPaused:
            return activeEmerald.opacity(0.32)
        case .permissionDenied, .cameraUnavailable:
            return errorCoral.opacity(0.32)
        default:
            return Color.primary.opacity(0.16)
        }
    }

    private func sensitivitySubtitle(for sensitivity: HeadGestureSensitivity) -> String {
        switch sensitivity {
        case .responsive:
            return "Subtle motion (~6° nod · ~8° shake)"
        case .balanced:
            return "Natural everyday motion (~8° nod · ~11° shake)"
        case .deliberate:
            return "Intentional motion (~11° nod · ~14° shake)"
        }
    }
}

struct HandsFreeDeckBanner: View {
    let status: HeadPoseStatus
    let liveTilt: CGPoint
    let invertMapping: Bool
    let isPaused: Bool
    let activeSource: ActiveTrackingSource

    private let activeEmerald = Color(red: 0.15, green: 0.68, blue: 0.43)
    private let warningAmber = Color(red: 0.88, green: 0.60, blue: 0.15)
    private let errorCoral = Color(red: 0.90, green: 0.29, blue: 0.27)

    private var promptText: String {
        if invertMapping {
            return "Keep? · Nod (→) · Shake (←)"
        }
        return "Trash? · Nod (←) · Shake (→)"
    }

    private var clampedTiltOffset: CGSize {
        let maxRadius: CGFloat = 5.5
        let clampedX = max(-1.0, min(1.0, liveTilt.x))
        let clampedY = max(-1.0, min(1.0, liveTilt.y))
        return CGSize(width: clampedX * maxRadius, height: -clampedY * maxRadius)
    }

    private var inlineStatus: (text: String, color: Color)? {
        let isAirPods = activeSource == .airPods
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
        switch status {
        case .tracking where !isPaused:
            return activeEmerald
        case .permissionDenied, .cameraUnavailable:
            return errorCoral
        case .calibrating, .pausedLookingAway, .noFace, .inactive, .tracking:
            return warningAmber
        }
    }

    var body: some View {
        VStack(spacing: 3) {
            HStack(spacing: 8) {
                ZStack {
                    Circle()
                        .fill(Color.primary.opacity(0.05))
                        .frame(width: 18, height: 18)
                        .overlay {
                            Circle()
                                .strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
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

                if activeSource != .none {
                    Label(activeSource.label, systemImage: activeSource.symbolName)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                }

                Text(promptText)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.primary.opacity(0.85))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .padding(.horizontal, 12)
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
                } else {
                    Text(" ")
                        .font(.caption2)
                }
            }
            .frame(height: 14)
        }
    }
}
