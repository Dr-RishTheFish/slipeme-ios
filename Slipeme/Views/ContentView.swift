import Photos
import SwiftUI
import UIKit

struct ContentView: View {
    @Bindable var viewModel: iOSDeckViewModel
    @State private var headPoseService = UnifiedHeadPoseService()
    @AppStorage("iosHandsFreeSourceMode") private var sourceModeRaw: String = HandsFreeSourceMode.auto.rawValue
    @AppStorage("iosHandsFreeSensitivity") private var sensitivityRaw: String = HeadGestureSensitivity.balanced.rawValue
    @AppStorage("iosHandsFreeInvertMapping") private var invertMapping: Bool = false
    @Environment(\.scenePhase) private var scenePhase
    @State private var showFolderPicker = false
    @State private var didInitialAutoScan = false

    private let destructiveCoral = Color(red: 0.90, green: 0.29, blue: 0.27)
    private let keepEmerald = Color(red: 0.15, green: 0.68, blue: 0.43)

    private var selectedSourceMode: HandsFreeSourceMode {
        HandsFreeSourceMode(rawValue: sourceModeRaw) ?? .auto
    }

    private var selectedSensitivity: HeadGestureSensitivity {
        HeadGestureSensitivity(rawValue: sensitivityRaw) ?? .balanced
    }

    private var shouldPauseHandsFree: Bool {
        let isCalibrating = headPoseService.calibrationStep != .idle
        return scenePhase != .active
            || viewModel.showTrashQueue
            || viewModel.showQuickSortSheet
            || viewModel.isScanning
            || viewModel.isCommittingTrash
            || (!isCalibrating && viewModel.filteredDeck.isEmpty)
    }

    private var relevantFilters: [iOSDeckFilter] {
        iOSDeckFilter.allCases.filter { filter in
            guard filter.isRelevant(for: viewModel.sourceKind) else { return false }
            return filter == .all || viewModel.count(for: filter) > 0
        }
    }

    var body: some View {
        ZStack {
            Color(.systemGroupedBackground)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                topBar

                if viewModel.totalReviewedAndPendingBytes > 0 {
                    reclaimHairlineBar
                }

                if !viewModel.deck.isEmpty {
                    smartFilterBar
                }

                if shouldShowContextStrip {
                    contextStatusStrip
                }

                if let errorMessage = viewModel.lastError {
                    errorBanner(message: errorMessage)
                }

                mainStage
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .environment(headPoseService)
                    .overlay {
                        if headPoseService.calibrationStep != .idle {
                            ZStack {
                                Color.black.opacity(0.18)
                                    .ignoresSafeArea()
                                HandsFreeCalibrationCard(headPoseService: headPoseService)
                                    .padding(20)
                            }
                            .transition(.opacity)
                        }
                    }
                    .overlay(alignment: .topTrailing) {
                        if headPoseService.isEnabled,
                           headPoseService.activeSource == .camera,
                           !headPoseService.isPaused,
                           (!viewModel.filteredDeck.isEmpty || headPoseService.calibrationStep != .idle) {
                            CameraFaceMappingOverlayCard(headPoseService: headPoseService)
                                .padding(.top, 8)
                                .padding(.trailing, 14)
                                .transition(.opacity.combined(with: .scale(scale: 0.94)))
                        }
                    }
            }
        }
        .sheet(isPresented: $viewModel.showTrashQueue) {
            TrashQueueSheet(viewModel: viewModel)
        }
        .sheet(isPresented: $showFolderPicker) {
            DocumentFolderPicker { url in
                viewModel.loadFilesFolder(url)
            }
        }
        .onAppear {
            syncHandsFreeConfiguration()
            if !didInitialAutoScan {
                didInitialAutoScan = true
                if viewModel.sourceKind == .photos,
                   (viewModel.photoAuthorizationStatus == .authorized || viewModel.photoAuthorizationStatus == .limited),
                   viewModel.deck.isEmpty {
                    viewModel.loadPhotoLibrary()
                }
            }
        }
        .onDisappear {
            headPoseService.stop()
        }
        .onChange(of: sourceModeRaw) { _, _ in
            headPoseService.setSourceMode(selectedSourceMode)
        }
        .onChange(of: sensitivityRaw) { _, _ in
            headPoseService.sensitivity = selectedSensitivity
        }
        .onChange(of: invertMapping) { _, newValue in
            headPoseService.invertMapping = newValue
        }
        .onChange(of: shouldPauseHandsFree) { _, newValue in
            headPoseService.setPaused(newValue)
        }
        .onChange(of: headPoseService.isEnabled) { _, _ in
            syncHandsFreeConfiguration()
        }
    }

    private var sourcePickerBinding: Binding<CleanableSourceKind> {
        Binding(
            get: { viewModel.sourceKind },
            set: { newSource in
                guard viewModel.sourceKind != newSource else { return }
                viewModel.sourceKind = newSource
                viewModel.activeFilter = .all
                viewModel.lastError = nil

                switch newSource {
                case .photos:
                    if viewModel.photoAuthorizationStatus == .authorized || viewModel.photoAuthorizationStatus == .limited {
                        viewModel.loadPhotoLibrary()
                    } else {
                        viewModel.deck = []
                    }
                case .files:
                    if let folderURL = viewModel.selectedFolderURL {
                        viewModel.loadFilesFolder(folderURL)
                    } else {
                        viewModel.deck = []
                    }
                }
            }
        )
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            Picker("Source", selection: sourcePickerBinding) {
                ForEach(CleanableSourceKind.allCases) { kind in
                    Text(kind.title).tag(kind)
                }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 164)

            Spacer(minLength: 6)

            HandsFreeToolbarControl(
                headPoseService: headPoseService,
                sourceModeRaw: $sourceModeRaw,
                sensitivityRaw: $sensitivityRaw,
                invertMapping: $invertMapping
            )

            trashQueuePill
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color.primary.opacity(0.08))
                .frame(height: 0.5)
        }
    }

    private var trashQueuePill: some View {
        let count = viewModel.stagedForTrash.count
        let hasItems = count > 0
        let fraction = min(1.0, max(0.0, viewModel.reclaimedFraction))

        return Button {
            viewModel.showTrashQueue = true
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "trash")
                    .font(.caption.weight(.semibold))
                Text(hasItems ? "\(count) · \(viewModel.formattedReclaimedSize)" : "Queue · 0")
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
                    .lineLimit(1)
            }
            .foregroundStyle(hasItems ? destructiveCoral : .secondary)
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .background {
                if hasItems {
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            destructiveCoral.opacity(0.08)
                            destructiveCoral.opacity(0.16)
                                .frame(width: max(0, proxy.size.width * fraction))
                                .animation(.spring(response: 0.36, dampingFraction: 0.85), value: fraction)
                        }
                    }
                } else {
                    Rectangle().fill(.regularMaterial)
                }
            }
            .clipShape(Capsule())
            .overlay {
                Capsule()
                    .strokeBorder(
                        hasItems ? destructiveCoral.opacity(0.30) : Color.primary.opacity(0.10),
                        lineWidth: 1
                    )
            }
        }
        .buttonStyle(.plain)
    }

    private var reclaimHairlineBar: some View {
        let fraction = min(1.0, max(0.0, viewModel.reclaimedFraction))
        return GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Color.primary.opacity(0.04)
                destructiveCoral.opacity(0.75)
                    .frame(width: max(0, proxy.size.width * fraction))
                    .animation(.spring(response: 0.36, dampingFraction: 0.85), value: fraction)
            }
        }
        .frame(height: 2.5)
    }

    private var smartFilterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(relevantFilters) { filter in
                    let isSelected = viewModel.activeFilter == filter
                    let itemCount = viewModel.count(for: filter)

                    Button {
                        withAnimation(.easeOut(duration: 0.16)) {
                            viewModel.activeFilter = filter
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: filter.symbolName)
                                .font(.caption2.weight(.semibold))
                            Text(filter.title)
                                .font(.caption.weight(.medium))
                            Text("\(itemCount)")
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .monospacedDigit()
                                .opacity(0.75)
                        }
                        .foregroundStyle(isSelected ? Color.white : .primary.opacity(0.82))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(
                            isSelected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.regularMaterial),
                            in: Capsule()
                        )
                        .overlay {
                            Capsule()
                                .strokeBorder(
                                    isSelected ? Color.accentColor : Color.primary.opacity(0.09),
                                    lineWidth: 1
                                )
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color.primary.opacity(0.06))
                .frame(height: 0.5)
        }
    }

    private var shouldShowContextStrip: Bool {
        if viewModel.sourceKind == .files && viewModel.selectedFolderURL != nil {
            return true
        }
        return !viewModel.progressText.isEmpty || viewModel.keptInSessionMemoryCount > 0
    }

    private var contextStatusStrip: some View {
        HStack(spacing: 10) {
            if viewModel.sourceKind == .files, let folderURL = viewModel.selectedFolderURL {
                Button {
                    showFolderPicker = true
                } label: {
                    Label(folderURL.lastPathComponent, systemImage: "folder")
                        .font(.caption.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(.regularMaterial, in: Capsule())
                        .overlay {
                            Capsule()
                                .strokeBorder(Color.primary.opacity(0.09), lineWidth: 1)
                        }
                }
                .buttonStyle(.plain)
            }

            if !viewModel.progressText.isEmpty {
                Text(viewModel.progressText)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            Spacer(minLength: 8)

            if viewModel.keptInSessionMemoryCount > 0 {
                Button {
                    viewModel.resetKeptForCurrentSource()
                } label: {
                    Label("Reset Kept (\(viewModel.keptInSessionMemoryCount))", systemImage: "arrow.counterclockwise")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.primary.opacity(0.05), in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
    }

    private func errorBanner(message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(destructiveCoral)

            Text(message)
                .font(.caption)
                .foregroundStyle(.primary)
                .lineLimit(2)

            Spacer()

            Button {
                viewModel.lastError = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(destructiveCoral.opacity(0.09))
    }

    @ViewBuilder
    private var mainStage: some View {
        if viewModel.isScanning {
            scanningView
        } else if viewModel.sourceKind == .photos && (viewModel.photoAuthorizationStatus == .denied || viewModel.photoAuthorizationStatus == .restricted) {
            photoPermissionDeniedView
        } else if viewModel.sourceKind == .photos && viewModel.photoAuthorizationStatus == .notDetermined {
            photoOnboardingView
        } else if viewModel.sourceKind == .files && viewModel.selectedFolderURL == nil {
            filesOnboardingView
        } else if viewModel.deck.isEmpty {
            completionView
        } else if viewModel.filteredDeck.isEmpty {
            filteredEmptyView
        } else {
            SwipeDeckView(viewModel: viewModel, headPoseService: headPoseService)
        }
    }

    private var scanningView: some View {
        VStack(spacing: 14) {
            ProgressView()
                .controlSize(.regular)

            Text(
                viewModel.sourceKind == .photos
                    ? "Scanning Photo Library…"
                    : "Scanning \(viewModel.selectedFolderURL?.lastPathComponent ?? "folder")…"
            )
            .font(.headline.weight(.medium))
            .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var photoOnboardingView: some View {
        VStack(spacing: 20) {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color.primary.opacity(0.05))
                    .frame(width: 64, height: 64)
                Image(systemName: "photo.stack")
                    .font(.system(size: 28, weight: .regular))
                    .foregroundStyle(Color.accentColor)
            }

            VStack(spacing: 6) {
                Text("Triage Your Photo Library")
                    .font(.title3.weight(.semibold))

                Text("Surface screenshots, burst look-alikes, and large videos on-device. Previews may download from iCloud. Deletions can sync across devices.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            Button("Scan Photo Library") {
                viewModel.loadPhotoLibrary()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
        .padding(28)
        .frame(maxWidth: 380)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.09), lineWidth: 1)
        }
        .padding(20)
    }

    private var photoPermissionDeniedView: some View {
        VStack(spacing: 18) {
            Image(systemName: "photo.badge.exclamationmark")
                .font(.system(size: 36, weight: .light))
                .foregroundStyle(destructiveCoral)

            VStack(spacing: 6) {
                Text("Photo Library Access Needed")
                    .font(.title3.weight(.semibold))

                Text("Allow Photos access in iOS Settings so Slipeme can review screenshots, bursts, and large videos.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            HStack(spacing: 12) {
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
                .buttonStyle(.borderedProminent)

                Button("Switch to Files") {
                    viewModel.sourceKind = .files
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(28)
        .frame(maxWidth: 380)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.09), lineWidth: 1)
        }
        .padding(20)
    }

    private var filesOnboardingView: some View {
        VStack(spacing: 20) {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color.primary.opacity(0.05))
                    .frame(width: 64, height: 64)
                Image(systemName: "folder.badge.plus")
                    .font(.system(size: 28, weight: .regular))
                    .foregroundStyle(Color.accentColor)
            }

            VStack(spacing: 6) {
                Text("Choose a Files Folder")
                    .font(.title3.weight(.semibold))

                Text("Review Downloads, iCloud Drive folders, PDFs, and duplicate files one card at a time.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            Button("Browse Files…") {
                showFolderPicker = true
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
        .padding(28)
        .frame(maxWidth: 380)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.09), lineWidth: 1)
        }
        .padding(20)
    }

    private var filteredEmptyView: some View {
        VStack(spacing: 16) {
            Image(systemName: viewModel.activeFilter.symbolName)
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(.secondary)

            Text("No items match \(viewModel.activeFilter.title)")
                .font(.headline)

            Text("All matching clutter items in this category have been triaged.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            Button("Show All (\(viewModel.deck.count))") {
                withAnimation(.easeOut(duration: 0.16)) {
                    viewModel.activeFilter = .all
                }
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(28)
        .frame(maxWidth: 360)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.09), lineWidth: 1)
        }
        .padding(20)
    }

    private var completionView: some View {
        VStack(spacing: 20) {
            VStack(spacing: 8) {
                Image(systemName: "checkmark.circle")
                    .font(.system(size: 34, weight: .light))
                    .foregroundStyle(keepEmerald)

                Text("Review Complete")
                    .font(.title3.weight(.semibold))

                Text(completionSubtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            HStack(spacing: 0) {
                statCell(title: "Kept", value: "\(viewModel.keptItems.count)", accent: keepEmerald)
                Divider().frame(height: 38)
                statCell(
                    title: "Staged",
                    value: "\(viewModel.stagedForTrash.count)",
                    accent: viewModel.stagedForTrash.isEmpty ? .secondary : destructiveCoral
                )
                Divider().frame(height: 38)
                statCell(title: "Sorted", value: "\(viewModel.movedItems.count)", accent: Color.accentColor)
                Divider().frame(height: 38)
                statCell(title: "Skipped", value: "\(viewModel.skippedItems.count)", accent: .secondary)
            }
            .padding(.vertical, 14)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            VStack(spacing: 10) {
                if !viewModel.stagedForTrash.isEmpty {
                    Button {
                        viewModel.showTrashQueue = true
                    } label: {
                        Text("Review Trash Queue (\(viewModel.stagedForTrash.count))")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(destructiveCoral)
                }

                HStack(spacing: 10) {
                    if viewModel.sourceKind == .files {
                        Button("Choose Folder…") {
                            showFolderPicker = true
                        }
                        .buttonStyle(.bordered)
                    } else {
                        Button("Rescan Photos") {
                            viewModel.loadPhotoLibrary()
                        }
                        .buttonStyle(.bordered)
                    }

                    if viewModel.keptInSessionMemoryCount > 0 {
                        Button("Reset Kept (\(viewModel.keptInSessionMemoryCount))") {
                            viewModel.resetKeptForCurrentSource()
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
        }
        .padding(26)
        .frame(maxWidth: 380)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.09), lineWidth: 1)
        }
        .padding(20)
    }

    private var completionSubtitle: String {
        let reviewed = viewModel.keptItems.count
            + viewModel.stagedForTrash.count
            + viewModel.skippedItems.count
            + viewModel.movedItems.count

        if viewModel.totalScannedCount == 0 {
            return viewModel.sourceKind == .photos
                ? "No photos or videos found to review."
                : "No visible items found in this folder."
        }
        if reviewed == 0 && viewModel.keptInSessionMemoryCount > 0 {
            return "Everything here is remembered as Kept from earlier sessions."
        }
        return viewModel.sourceKind == .photos
            ? "You finished reviewing your Photo Library."
            : "You finished reviewing “\(viewModel.selectedFolderURL?.lastPathComponent ?? "folder")”."
    }

    private func statCell(title: String, value: String, accent: Color) -> some View {
        VStack(spacing: 3) {
            Text(value)
                .font(.title3.weight(.semibold))
                .foregroundStyle(accent)
                .monospacedDigit()
            Text(title)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private func syncHandsFreeConfiguration() {
        headPoseService.setSourceMode(selectedSourceMode)
        headPoseService.sensitivity = selectedSensitivity
        headPoseService.invertMapping = invertMapping
        headPoseService.setPaused(shouldPauseHandsFree)
    }
}
