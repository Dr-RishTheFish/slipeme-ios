import AVFoundation
import Observation
import PDFKit
import Photos
import SwiftUI
import UIKit

enum InlinePreviewKind: Equatable {
    case pdf
    case video
    case audio

    init?(fileExtension: String) {
        switch fileExtension.lowercased() {
        case "pdf":
            self = .pdf
        case "mp4", "mov", "m4v":
            self = .video
        case "mp3", "m4a", "wav", "aac":
            self = .audio
        default:
            return nil
        }
    }
}

struct InlinePreviewView: View {
    let itemID: String
    let url: URL
    let fileExtension: String
    let kind: InlinePreviewKind

    var body: some View {
        switch kind {
        case .pdf:
            InlinePDFPeekView(itemID: itemID, url: url)
        case .video, .audio:
            InlineMediaPeekView(
                itemID: itemID,
                source: .fileURL(url),
                fileExtension: fileExtension,
                isVideo: kind == .video
            )
        }
    }
}

struct InlinePhotoVideoPeekView: View {
    let itemID: String
    let phAssetLocalIdentifier: String

    var body: some View {
        InlineMediaPeekView(
            itemID: itemID,
            source: .photoAsset(localIdentifier: phAssetLocalIdentifier),
            fileExtension: "VIDEO",
            isVideo: true
        )
    }
}

// MARK: - PDF Peek

private struct InlinePDFPeekView: View {
    let itemID: String
    let url: URL

    @Environment(\.displayScale) private var displayScale
    @State private var renderer: PDFDocumentRenderer?
    @State private var pageIndex: Int = 0
    @State private var pageCount: Int = 0
    @State private var pageImage: UIImage?
    @State private var didFailLoad = false

    var body: some View {
        ZStack {
            if let pageImage {
                Image(uiImage: pageImage)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: 320, maxHeight: 190)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
                    }
                    .shadow(color: .black.opacity(0.10), radius: 8, x: 0, y: 3)
                    .padding(.top, 10)
                    .padding(.bottom, pageCount > 0 ? 38 : 12)
            } else if didFailLoad {
                Image(systemName: "doc.richtext")
                    .font(.system(size: 46, weight: .light))
                    .foregroundStyle(.secondary)
            } else {
                ProgressView()
                    .controlSize(.small)
            }

            if pageCount > 0 {
                VStack {
                    Spacer()
                    HStack(spacing: 10) {
                        Button {
                            guard pageIndex > 0 else { return }
                            pageIndex -= 1
                        } label: {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 12, weight: .semibold))
                                .frame(width: 24, height: 24)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(pageIndex <= 0)
                        .opacity(pageIndex <= 0 ? 0.35 : 0.9)

                        Text("\(pageIndex + 1) / \(pageCount)")
                            .font(.system(size: 12, weight: .medium, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(.primary.opacity(0.85))

                        Button {
                            guard pageIndex + 1 < pageCount else { return }
                            pageIndex += 1
                        } label: {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .semibold))
                                .frame(width: 24, height: 24)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(pageIndex + 1 >= pageCount)
                        .opacity(pageIndex + 1 >= pageCount ? 0.35 : 0.9)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay {
                        Capsule()
                            .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
                    }
                    .shadow(color: .black.opacity(0.08), radius: 4, y: 2)
                    .padding(.bottom, 10)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: PDFRenderKey(itemID: itemID, pageIndex: pageIndex)) {
            await renderCurrentPage()
        }
        .onChange(of: itemID) { _, _ in
            renderer = nil
            pageIndex = 0
            pageCount = 0
            pageImage = nil
            didFailLoad = false
        }
    }

    private func renderCurrentPage() async {
        let activeRenderer: PDFDocumentRenderer
        if let existing = renderer, existing.url == url {
            activeRenderer = existing
        } else {
            let created = PDFDocumentRenderer(url: url)
            renderer = created
            activeRenderer = created
        }

        let scale = max(displayScale, 2.0)
        let targetPixelSize = CGSize(width: 320 * scale, height: 190 * scale)
        let targetPage = pageIndex

        let result = await Task.detached(priority: .userInitiated) {
            activeRenderer.renderPage(at: targetPage, pixelSize: targetPixelSize)
        }.value

        guard !Task.isCancelled else { return }

        if result.pageCount == 0 || result.cgImage == nil {
            pageCount = result.pageCount
            pageImage = nil
            didFailLoad = true
            return
        }

        pageCount = result.pageCount
        if pageIndex >= result.pageCount {
            pageIndex = max(0, result.pageCount - 1)
        }
        if let cgImage = result.cgImage {
            pageImage = UIImage(cgImage: cgImage, scale: scale, orientation: .up)
            didFailLoad = false
        }
    }
}

private struct PDFRenderKey: Equatable {
    let itemID: String
    let pageIndex: Int
}

private final class PDFDocumentRenderer: @unchecked Sendable {
    let url: URL
    private let lock = NSLock()
    private var cachedDocument: PDFDocument?
    private var didAttemptLoad = false

    init(url: URL) {
        self.url = url
    }

    func renderPage(at index: Int, pixelSize: CGSize) -> (pageCount: Int, cgImage: CGImage?) {
        lock.lock()
        defer { lock.unlock() }

        let didAccess = url.startAccessingSecurityScopedResource()
        defer {
            if didAccess {
                url.stopAccessingSecurityScopedResource()
            }
        }

        if !didAttemptLoad {
            cachedDocument = PDFDocument(url: url)
            didAttemptLoad = true
        }

        guard let document = cachedDocument, document.pageCount > 0 else {
            return (0, nil)
        }

        let clampedIndex = max(0, min(document.pageCount - 1, index))
        guard let page = document.page(at: clampedIndex) else {
            return (document.pageCount, nil)
        }

        let thumb = page.thumbnail(of: pixelSize, for: .mediaBox)
        return (document.pageCount, thumb.cgImage)
    }
}

// MARK: - Audio / Video Peek

private enum InlineMediaSource: Equatable {
    case fileURL(URL)
    case photoAsset(localIdentifier: String)
}

private struct InlineMediaPeekView: View {
    let itemID: String
    let source: InlineMediaSource
    let fileExtension: String
    let isVideo: Bool

    @State private var controller = InlineMediaController()

    var body: some View {
        ZStack(alignment: .bottom) {
            if isVideo, let player = controller.player {
                AVPlayerLayerView(player: player)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, 12)
                    .padding(.bottom, 50)
            } else if isVideo {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(0.04))
                    if controller.didFailLoad {
                        Image(systemName: "video.slash")
                            .font(.system(size: 32, weight: .light))
                            .foregroundStyle(.secondary)
                    } else {
                        ProgressView()
                            .controlSize(.small)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 12)
                .padding(.bottom, 50)
            } else {
                audioVisual
                    .padding(.bottom, 36)
            }

            controlsBar
                .padding(.horizontal, 14)
                .padding(.bottom, 10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            controller.load(source: source)
        }
        .onChange(of: itemID) { _, _ in
            controller.load(source: source)
        }
        .onDisappear {
            controller.teardown()
        }
    }

    private var audioVisual: some View {
        VStack(spacing: 8) {
            ZStack {
                Circle()
                    .fill(Color.primary.opacity(0.05))
                    .frame(width: 64, height: 64)
                    .overlay {
                        Circle()
                            .strokeBorder(Color.primary.opacity(0.09), lineWidth: 1)
                    }

                Image(systemName: controller.isPlaying ? "waveform" : "speaker.wave.2")
                    .font(.system(size: 26, weight: .light))
                    .foregroundStyle(controller.isPlaying ? Color.accentColor : Color.secondary)
                    .symbolEffect(.variableColor.iterative, isActive: controller.isPlaying)
            }

            Text(fileExtension.uppercased())
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var controlsBar: some View {
        HStack(spacing: 10) {
            Button {
                controller.togglePlayback()
            } label: {
                Image(systemName: controller.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!controller.isReady)

            MediaScrubBar(
                progress: controller.progress,
                isEnabled: controller.duration > 0
            ) { fraction in
                controller.seek(to: fraction)
            }

            Text(timeLabel)
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay {
            Capsule()
                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.08), radius: 5, y: 2)
    }

    private var timeLabel: String {
        let current = formatTime(controller.currentTime)
        let total = controller.duration > 0 ? formatTime(controller.duration) : "--:--"
        return "\(current) / \(total)"
    }

    private func formatTime(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let rounded = Int(seconds.rounded(.down))
        let mins = rounded / 60
        let secs = rounded % 60
        return String(format: "%d:%02d", mins, secs)
    }
}

private struct MediaScrubBar: View {
    let progress: Double
    let isEnabled: Bool
    let onSeek: (Double) -> Void

    var body: some View {
        GeometryReader { proxy in
            let clamped = max(0, min(1, progress))
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(0.14))
                    .frame(height: 5)

                Capsule()
                    .fill(Color.primary.opacity(0.75))
                    .frame(width: max(6, proxy.size.width * clamped), height: 5)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard isEnabled, proxy.size.width > 0 else { return }
                        let fraction = max(0, min(1, Double(value.location.x / proxy.size.width)))
                        onSeek(fraction)
                    }
            )
        }
        .frame(height: 22)
    }
}

private struct AVPlayerLayerView: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PlayerHostView {
        let view = PlayerHostView()
        view.playerLayer.player = player
        view.playerLayer.videoGravity = .resizeAspect
        return view
    }

    func updateUIView(_ uiView: PlayerHostView, context: Context) {
        if uiView.playerLayer.player !== player {
            uiView.playerLayer.player = player
        }
    }

    final class PlayerHostView: UIView {
        override class var layerClass: AnyClass {
            AVPlayerLayer.self
        }

        var playerLayer: AVPlayerLayer {
            layer as! AVPlayerLayer
        }
    }
}

@MainActor
@Observable
private final class InlineMediaController {
    var player: AVPlayer?
    var isPlaying = false
    var isReady = false
    var didFailLoad = false
    var currentTime: Double = 0
    var duration: Double = 0

    private var loadedSource: InlineMediaSource?
    private var securityScopedURL: URL?
    private var photoRequestID: PHImageRequestID = PHInvalidImageRequestID
    private var timeObserverToken: Any?
    private var endObserverToken: NSObjectProtocol?
    private var durationTask: Task<Void, Never>?

    var progress: Double {
        guard duration > 0 else { return 0 }
        return max(0, min(1, currentTime / duration))
    }

    func load(source: InlineMediaSource) {
        if loadedSource == source, (player != nil || photoRequestID != PHInvalidImageRequestID) {
            return
        }
        teardown()
        loadedSource = source

        switch source {
        case .fileURL(let url):
            if url.startAccessingSecurityScopedResource() {
                securityScopedURL = url
            }
            configurePlayer(with: AVURLAsset(url: url))

        case .photoAsset(let localIdentifier):
            let fetchResult = PHAsset.fetchAssets(withLocalIdentifiers: [localIdentifier], options: nil)
            guard let asset = fetchResult.firstObject else {
                didFailLoad = true
                return
            }

            let options = PHVideoRequestOptions()
            options.isNetworkAccessAllowed = true
            options.deliveryMode = .automatic

            photoRequestID = PHImageManager.default().requestAVAsset(forVideo: asset, options: options) { [weak self] avAsset, _, _ in
                let sendableBox = SendableAssetBox(asset: avAsset)
                Task { @MainActor [weak self] in
                    guard let self, self.loadedSource == source else { return }
                    self.photoRequestID = PHInvalidImageRequestID
                    guard let resolvedAsset = sendableBox.asset else {
                        self.didFailLoad = true
                        return
                    }
                    self.configurePlayer(with: resolvedAsset)
                }
            }
        }
    }

    func togglePlayback() {
        guard let player else { return }
        if isPlaying {
            player.pause()
            isPlaying = false
        } else {
            if duration > 0 && currentTime >= max(0, duration - 0.05) {
                player.seek(to: .zero)
                currentTime = 0
            }
            player.play()
            isPlaying = true
        }
    }

    func seek(to fraction: Double) {
        guard let player, duration > 0 else { return }
        let targetSeconds = max(0, min(duration, fraction * duration))
        let cmTime = CMTime(seconds: targetSeconds, preferredTimescale: 600)
        currentTime = targetSeconds
        player.seek(to: cmTime, toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func teardown() {
        durationTask?.cancel()
        durationTask = nil

        if photoRequestID != PHInvalidImageRequestID {
            PHImageManager.default().cancelImageRequest(photoRequestID)
            photoRequestID = PHInvalidImageRequestID
        }

        if let endObserverToken {
            NotificationCenter.default.removeObserver(endObserverToken)
            self.endObserverToken = nil
        }

        if let timeObserverToken, let player {
            player.removeTimeObserver(timeObserverToken)
            self.timeObserverToken = nil
        }

        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
        loadedSource = nil
        isPlaying = false
        isReady = false
        didFailLoad = false
        currentTime = 0
        duration = 0

        if let securityScopedURL {
            securityScopedURL.stopAccessingSecurityScopedResource()
            self.securityScopedURL = nil
        }
    }

    private func configurePlayer(with asset: AVAsset) {
        let playerItem = AVPlayerItem(asset: asset)
        let avPlayer = AVPlayer(playerItem: playerItem)
        avPlayer.actionAtItemEnd = .pause
        self.player = avPlayer
        self.isReady = true
        self.didFailLoad = false

        let interval = CMTime(seconds: 0.08, preferredTimescale: 600)
        timeObserverToken = avPlayer.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            let seconds = CMTimeGetSeconds(time)
            MainActor.assumeIsolated {
                guard let self, seconds.isFinite else { return }
                self.currentTime = max(0, seconds)
            }
        }

        endObserverToken = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification,
            object: playerItem,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.isPlaying = false
            }
        }

        durationTask = Task { [weak self] in
            if let loadedDuration = try? await asset.load(.duration) {
                let seconds = CMTimeGetSeconds(loadedDuration)
                guard let self, !Task.isCancelled, seconds.isFinite, seconds > 0 else { return }
                self.duration = seconds
            }
        }
    }
}

private struct SendableAssetBox: @unchecked Sendable {
    let asset: AVAsset?
}
