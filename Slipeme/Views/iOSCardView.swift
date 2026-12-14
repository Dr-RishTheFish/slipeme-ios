import Observation
import Photos
import QuickLookThumbnailing
import SwiftUI
import UIKit

struct iOSCardView: View {
    let item: CleanableItem
    var cardWidth: CGFloat = 356
    var cardHeight: CGFloat = 446
    var onQuickLook: (() -> Void)? = nil
    var onKeepPairedFolderAndStageArchive: (() -> Void)? = nil

    @Environment(\.displayScale) private var displayScale
    @State private var photoLoader = PhotoImageLoader()
    @State private var fileThumbnail: UIImage?
    @State private var isContentThumbnail = false

    private let pairedActionTint = Color(red: 0.72, green: 0.45, blue: 0.18)

    private var previewHeight: CGFloat {
        max(190, cardHeight * 0.54)
    }

    var body: some View {
        VStack(spacing: 0) {
            previewArea
                .frame(height: previewHeight)
                .frame(maxWidth: .infinity)
                .background(Color.primary.opacity(0.025))
                .overlay(alignment: .bottom) {
                    Rectangle()
                        .fill(Color.primary.opacity(0.08))
                        .frame(height: 1)
                }

            metadataArea
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(.horizontal, 18)
                .padding(.vertical, 14)
        }
        .frame(width: cardWidth, height: cardHeight)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
        }
        .task(id: item.id) {
            await loadPreview()
        }
        .onDisappear {
            photoLoader.cancel()
        }
    }

    @ViewBuilder
    private var previewArea: some View {
        ZStack(alignment: .topTrailing) {
            if item.sourceKind == .photos {
                photoPreviewContent
            } else {
                filePreviewContent
            }

            topRightPreviewBadge
                .padding(10)
                .allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private var photoPreviewContent: some View {
        if item.isVideo, let assetID = item.phAssetLocalIdentifier {
            InlinePhotoVideoPeekView(itemID: item.id, phAssetLocalIdentifier: assetID)
        } else {
            ZStack(alignment: .topLeading) {
                if let image = photoLoader.image {
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(maxWidth: cardWidth - 28, maxHeight: previewHeight - 24)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                        }
                        .shadow(color: .black.opacity(0.10), radius: 8, x: 0, y: 3)
                        .padding(12)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if photoLoader.didFailLoad {
                    Image(systemName: item.isVideo ? "video" : "photo")
                        .font(.system(size: 46, weight: .light))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ProgressView()
                        .controlSize(.small)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }

                if item.isLivePhoto {
                    Label("LIVE", systemImage: "livephoto")
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundStyle(.primary.opacity(0.85))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay {
                            Capsule()
                                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
                        }
                        .padding(10)
                        .allowsHitTesting(false)
                }
            }
        }
    }

    @ViewBuilder
    private var filePreviewContent: some View {
        if item.isDirectory {
            folderPeekPreview
        } else if let url = item.url, let inlineKind = InlinePreviewKind(fileExtension: item.fileExtension) {
            InlinePreviewView(
                itemID: item.id,
                url: url,
                fileExtension: item.fileExtension,
                kind: inlineKind
            )
        } else if let fileThumbnail, isContentThumbnail {
            Image(uiImage: fileThumbnail)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(maxWidth: cardWidth - 36, maxHeight: previewHeight - 28)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                }
                .shadow(color: .black.opacity(0.10), radius: 8, x: 0, y: 3)
                .padding(14)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let fileThumbnail {
            Image(uiImage: fileThumbnail)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 82, height: 82)
                .shadow(color: .black.opacity(0.08), radius: 6, x: 0, y: 2)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            Image(systemName: fallbackFileSymbol)
                .font(.system(size: 48, weight: .light))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private var topRightPreviewBadge: some View {
        if item.sourceKind == .photos {
            if let durationText = item.formattedDuration, item.isVideo {
                badgeCapsule(durationText)
            } else if item.pixelWidth > 0 && item.pixelHeight > 0 {
                badgeCapsule("\(item.pixelWidth)×\(item.pixelHeight)")
            }
        } else if !item.fileExtension.isEmpty && !item.isDirectory {
            badgeCapsule(item.fileExtension.uppercased())
        }
    }

    private func badgeCapsule(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold, design: .monospaced))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 3.5)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay {
                Capsule()
                    .strokeBorder(Color.primary.opacity(0.09), lineWidth: 1)
            }
    }

    private var folderPeekPreview: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.accentColor.opacity(0.10))
                    .frame(width: 58, height: 58)
                Image(systemName: "folder.fill")
                    .font(.system(size: 28, weight: .medium))
                    .foregroundStyle(Color.accentColor)
            }

            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    Label("Folder Peek", systemImage: "folder")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    Spacer()

                    Text(folderBadgeText)
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                }

                Divider()
                    .opacity(0.4)

                if item.folderPeekItems.isEmpty {
                    Text("No visible items inside")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(item.folderPeekItems.prefix(4).enumerated()), id: \.offset) { _, childName in
                            HStack(spacing: 6) {
                                Image(systemName: childName.contains(".") ? "doc" : "folder")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                                    .frame(width: 12)
                                Text(childName)
                                    .font(.caption)
                                    .foregroundStyle(.primary.opacity(0.85))
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        }
                    }
                }
            }
            .padding(11)
            .frame(maxWidth: .infinity, maxHeight: 152, alignment: .topLeading)
            .background(Color(.secondarySystemBackground).opacity(0.65), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            }
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var metadataArea: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(item.title)
                .font(.title3.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(2)
                .truncationMode(.middle)
                .fixedSize(horizontal: false, vertical: true)

            if !item.clutterSignals.isEmpty {
                SignalFlowLayout(spacing: 6) {
                    ForEach(item.clutterSignals) { signal in
                        let tint = signalTint(for: signal)
                        Label(signalTitle(for: signal), systemImage: signal.symbolName)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(tint)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(tint.opacity(0.11), in: Capsule())
                            .overlay {
                                Capsule()
                                    .strokeBorder(tint.opacity(0.22), lineWidth: 1)
                            }
                    }
                }
            }

            if let pairedFolderName = item.pairedFolderName {
                let archiveLabel = item.fileExtension.isEmpty ? "archive" : ".\(item.fileExtension)"
                Button {
                    onKeepPairedFolderAndStageArchive?()
                } label: {
                    Label("Keep \"\(pairedFolderName)/\" & Stage \(archiveLabel)", systemImage: "checkmark.circle")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(pairedActionTint)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(pairedActionTint.opacity(0.12), in: Capsule())
                        .overlay {
                            Capsule()
                                .strokeBorder(pairedActionTint.opacity(0.28), lineWidth: 1)
                        }
                }
                .buttonStyle(.plain)
                .disabled(onKeepPairedFolderAndStageArchive == nil)
            }

            Spacer(minLength: 2)

            HStack(spacing: 8) {
                Text(metadataLine)
                    .font(.system(size: 12, weight: .regular, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer()

                if let url = item.url {
                    ShareLink(item: url) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 28, height: 26)
                            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                            }
                    }
                    .buttonStyle(.plain)
                }

                if let onQuickLook, item.url != nil {
                    Button(action: onQuickLook) {
                        Image(systemName: "eye")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 28, height: 26)
                            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                            }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func signalTitle(for signal: iOSClutterSignal) -> String {
        if signal == .similarShot && item.similarClusterCount > 1 {
            return "Similar (\(item.similarClusterCount))"
        }
        return signal.label
    }

    private var folderBadgeText: String {
        let count = item.folderPeekItems.count
        if count == 0 { return "Empty" }
        if count >= 4 { return "4+ items" }
        return "\(count) \(count == 1 ? "item" : "items")"
    }

    private var metadataLine: String {
        var parts = [item.formattedSize, item.formattedAge]
        if item.sourceKind == .photos {
            if let duration = item.formattedDuration, item.isVideo {
                parts.append(duration)
            } else if item.isLivePhoto {
                parts.append("Live Photo")
            } else if item.pixelWidth > 0 && item.pixelHeight > 0 {
                parts.append("\(item.pixelWidth)×\(item.pixelHeight)")
            }
        } else if item.isDirectory {
            parts.append("folder")
        } else if !item.fileExtension.isEmpty {
            parts.append(".\(item.fileExtension)")
        }
        return parts.joined(separator: " · ")
    }

    private var fallbackFileSymbol: String {
        switch item.fileExtension.lowercased() {
        case "zip", "tar", "tgz", "gz", "7z", "rar":
            return "doc.zipper"
        case "pdf":
            return "doc.richtext"
        case "dmg", "pkg", "ipa":
            return "shippingbox"
        case "png", "jpg", "jpeg", "heic", "webp", "gif":
            return "photo"
        case "txt", "md", "rtf":
            return "doc.text"
        default:
            return "doc"
        }
    }

    private func signalTint(for signal: iOSClutterSignal) -> Color {
        switch signal {
        case .screenshot:
            return Color(red: 0.45, green: 0.38, blue: 0.85)
        case .largeVideo:
            return Color(red: 0.85, green: 0.50, blue: 0.12)
        case .similarShot:
            return Color(red: 0.18, green: 0.55, blue: 0.82)
        case .duplicateName:
            return Color(red: 0.86, green: 0.30, blue: 0.28)
        case .archiveWithExtractedFolder:
            return Color(red: 0.72, green: 0.45, blue: 0.18)
        case .largeFile:
            return Color(red: 0.26, green: 0.48, blue: 0.82)
        case .staleFile:
            return Color.secondary
        }
    }

    private func loadPreview() async {
        fileThumbnail = nil
        isContentThumbnail = false

        if item.sourceKind == .photos {
            guard !item.isVideo, let assetID = item.phAssetLocalIdentifier else {
                photoLoader.cancel()
                return
            }
            let scale = max(displayScale, 2.0)
            photoLoader.load(
                localIdentifier: assetID,
                targetPixelSize: CGSize(width: (cardWidth - 28) * scale, height: (previewHeight - 24) * scale)
            )
            return
        }

        photoLoader.cancel()
        guard !item.isDirectory,
              let url = item.url,
              InlinePreviewKind(fileExtension: item.fileExtension) == nil else {
            return
        }

        let scale = max(displayScale, 2.0)
        let targetSize = CGSize(width: cardWidth - 36, height: previewHeight - 28)

        let outcome = await Task.detached(priority: .userInitiated) { () -> (cgImage: CGImage?, isContent: Bool) in
            let didAccess = url.startAccessingSecurityScopedResource()
            defer {
                if didAccess {
                    url.stopAccessingSecurityScopedResource()
                }
            }

            let request = QLThumbnailGenerator.Request(
                fileAt: url,
                size: targetSize,
                scale: scale,
                representationTypes: .all
            )

            do {
                let rep = try await QLThumbnailGenerator.shared.generateBestRepresentation(for: request)
                let isContent = rep.type == .thumbnail || rep.type == .lowQualityThumbnail
                return (rep.uiImage.cgImage, isContent)
            } catch {
                return (nil, false)
            }
        }.value

        guard !Task.isCancelled else { return }
        isContentThumbnail = outcome.isContent
        if let cgImage = outcome.cgImage {
            fileThumbnail = UIImage(cgImage: cgImage, scale: scale, orientation: .up)
        }
    }
}

@MainActor
@Observable
private final class PhotoImageLoader {
    var image: UIImage?
    var didFailLoad = false

    private var currentAssetID: String?
    private var requestID: PHImageRequestID = PHInvalidImageRequestID

    func load(localIdentifier: String, targetPixelSize: CGSize) {
        if currentAssetID == localIdentifier, (image != nil || requestID != PHInvalidImageRequestID) {
            return
        }
        cancel()
        currentAssetID = localIdentifier

        let fetchResult = PHAsset.fetchAssets(withLocalIdentifiers: [localIdentifier], options: nil)
        guard let asset = fetchResult.firstObject else {
            didFailLoad = true
            return
        }

        let options = PHImageRequestOptions()
        options.deliveryMode = .opportunistic
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true

        requestID = PHImageManager.default().requestImage(
            for: asset,
            targetSize: targetPixelSize,
            contentMode: .aspectFit,
            options: options
        ) { [weak self] uiImage, info in
            let isDegraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
            let isCancelled = (info?[PHImageCancelledKey] as? Bool) ?? false
            let hasError = info?[PHImageErrorKey] != nil
            let box = SendableUIImageBox(image: uiImage)

            Task { @MainActor [weak self] in
                guard let self, self.currentAssetID == localIdentifier, !isCancelled else { return }
                if let resolved = box.image {
                    self.image = resolved
                    self.didFailLoad = false
                } else if !isDegraded || hasError {
                    self.didFailLoad = true
                }
                if !isDegraded {
                    self.requestID = PHInvalidImageRequestID
                }
            }
        }
    }

    func cancel() {
        if requestID != PHInvalidImageRequestID {
            PHImageManager.default().cancelImageRequest(requestID)
            requestID = PHInvalidImageRequestID
        }
        currentAssetID = nil
        image = nil
        didFailLoad = false
    }
}

private struct SendableUIImageBox: @unchecked Sendable {
    let image: UIImage?
}

private struct SignalFlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var currentX: CGFloat = 0
        var currentY: CGFloat = 0
        var lineHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX > 0, currentX + size.width > maxWidth {
                currentX = 0
                currentY += lineHeight + spacing
                lineHeight = 0
            }
            currentX += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }

        return CGSize(width: proposal.width ?? currentX, height: currentY + lineHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var currentX = bounds.minX
        var currentY = bounds.minY
        var lineHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX > bounds.minX, currentX + size.width > bounds.maxX {
                currentX = bounds.minX
                currentY += lineHeight + spacing
                lineHeight = 0
            }
            subview.place(at: CGPoint(x: currentX, y: currentY), proposal: ProposedViewSize(size))
            currentX += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
    }
}
