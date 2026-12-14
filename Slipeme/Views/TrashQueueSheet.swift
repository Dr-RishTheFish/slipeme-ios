import Photos
import SwiftUI
import UIKit

struct TrashQueueSheet: View {
    @Bindable var viewModel: iOSDeckViewModel
    @Environment(\.dismiss) private var dismiss

    private let destructiveCoral = Color(red: 0.90, green: 0.29, blue: 0.27)

    private var commitButtonTitle: String {
        let count = viewModel.stagedForTrash.count
        let noun = count == 1 ? "Item" : "Items"
        let hasPhotos = viewModel.stagedForTrash.contains { $0.sourceKind == .photos }
        let hasFiles = viewModel.stagedForTrash.contains { $0.sourceKind == .files }

        if hasPhotos && !hasFiles {
            return "Move \(count) \(noun) to Recently Deleted"
        }
        if hasFiles && !hasPhotos {
            return "Move \(count) \(noun) to Trash"
        }
        return "Delete \(count) Staged \(noun)"
    }

    private var reclaimSummaryText: String {
        let count = viewModel.stagedForTrash.count
        if count == 0 {
            return "Queue is empty"
        }
        let noun = count == 1 ? "item" : "items"
        return "\(count) \(noun) · \(viewModel.formattedReclaimedSize) to reclaim"
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if viewModel.stagedForTrash.isEmpty {
                    emptyState
                } else {
                    queueList
                }

                if let errorMessage = viewModel.lastError {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(destructiveCoral)
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                        Spacer()
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(destructiveCoral.opacity(0.08))
                }

                Divider()

                footer
            }
            .navigationTitle("Trash Queue")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Text(reclaimSummaryText)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }

                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") {
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .disabled(viewModel.isCommittingTrash)
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "trash")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(.tertiary)
            Text("Nothing staged for deletion")
                .font(.headline)
                .foregroundStyle(.secondary)
            Text("Swipe left on photos or files to review them here before removing.")
                .font(.subheadline)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 280)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }

    private var queueList: some View {
        List {
            ForEach(viewModel.stagedForTrash) { item in
                HStack(spacing: 12) {
                    TrashQueueThumbnail(item: item)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.title)
                            .font(.subheadline.weight(.medium))
                            .lineLimit(1)
                            .truncationMode(.middle)

                        HStack(spacing: 6) {
                            Text("\(item.formattedSize) · \(item.formattedAge)")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)

                            Text(item.sourceKind.title)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.tertiary)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(Color.primary.opacity(0.05), in: Capsule())
                        }
                    }

                    Spacer(minLength: 8)

                    Button("Restore") {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                            viewModel.restoreFromQueue(item)
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(viewModel.isCommittingTrash)
                }
                .padding(.vertical, 3)
            }
        }
        .listStyle(.plain)
    }

    private var footer: some View {
        VStack(spacing: 10) {
            Button(role: .destructive) {
                viewModel.commitTrash()
            } label: {
                HStack(spacing: 8) {
                    if viewModel.isCommittingTrash {
                        ProgressView()
                            .controlSize(.small)
                            .tint(.white)
                    }
                    Text(commitButtonTitle)
                        .fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .tint(destructiveCoral)
            .disabled(viewModel.stagedForTrash.isEmpty || viewModel.isCommittingTrash)
        }
        .padding(16)
        .background(.bar)
    }
}

private struct TrashQueueThumbnail: View {
    let item: CleanableItem
    @State private var photoThumb: UIImage?

    var body: some View {
        Group {
            if item.sourceKind == .photos, let photoThumb {
                Image(uiImage: photoThumb)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.primary.opacity(0.05))
                    Image(systemName: symbolName)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: 40, height: 40)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        }
        .task(id: item.id) {
            guard item.sourceKind == .photos,
                  let assetID = item.phAssetLocalIdentifier,
                  let asset = PHAsset.fetchAssets(withLocalIdentifiers: [assetID], options: nil).firstObject else {
                return
            }

            let options = PHImageRequestOptions()
            options.deliveryMode = .fastFormat
            options.resizeMode = .fast
            options.isNetworkAccessAllowed = true

            PHImageManager.default().requestImage(
                for: asset,
                targetSize: CGSize(width: 120, height: 120),
                contentMode: .aspectFill,
                options: options
            ) { image, _ in
                let box = QueueImageBox(image: image)
                Task { @MainActor in
                    photoThumb = box.image
                }
            }
        }
    }

    private var symbolName: String {
        if item.sourceKind == .photos {
            return item.isVideo ? "video" : "photo"
        }
        return item.isDirectory ? "folder.fill" : "doc"
    }
}

private struct QueueImageBox: @unchecked Sendable {
    let image: UIImage?
}
