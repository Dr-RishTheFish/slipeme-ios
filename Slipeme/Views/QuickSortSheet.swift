import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct DocumentFolderPicker: UIViewControllerRepresentable {
    let onPicked: (URL) -> Void

    @Environment(\.dismiss) private var dismiss

    func makeCoordinator() -> Coordinator {
        Coordinator(onPicked: onPicked, dismiss: dismiss)
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let controller = UIDocumentPickerViewController(forOpeningContentTypes: [.folder])
        controller.allowsMultipleSelection = false
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPicked: (URL) -> Void
        let dismiss: DismissAction

        init(onPicked: @escaping (URL) -> Void, dismiss: DismissAction) {
            self.onPicked = onPicked
            self.dismiss = dismiss
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            if let url = urls.first {
                onPicked(url)
            }
            dismiss()
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            dismiss()
        }
    }
}

struct QuickSortSheet: View {
    @Bindable var viewModel: iOSDeckViewModel
    let item: CleanableItem

    @Environment(\.dismiss) private var dismiss
    @State private var newAlbumTitle: String = ""
    @State private var showFolderPicker = false

    private let destructiveCoral = Color(red: 0.90, green: 0.29, blue: 0.27)

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                itemSummaryHeader

                Divider()

                if item.sourceKind == .photos {
                    photoAlbumsContent
                } else {
                    filesDestinationsContent
                }

                if let errorMessage = viewModel.lastError {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(destructiveCoral)
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                        Spacer()
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(destructiveCoral.opacity(0.09))
                }
            }
            .navigationTitle(item.sourceKind == .photos ? "Add to Album" : "Move to Folder")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Cancel") {
                        viewModel.lastError = nil
                        viewModel.showQuickSortSheet = false
                        dismiss()
                    }
                }
            }
            .sheet(isPresented: $showFolderPicker) {
                DocumentFolderPicker { folderURL in
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
                        viewModel.moveFileItem(item, to: folderURL)
                    }
                }
            }
        }
    }

    private var itemSummaryHeader: some View {
        HStack(spacing: 10) {
            Image(systemName: item.sourceKind == .photos ? (item.isVideo ? "video.fill" : "photo.fill") : (item.isDirectory ? "folder.fill" : "doc.fill"))
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 32, height: 32)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)

                Text("\(item.formattedSize) · \(item.formattedAge)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Color(.secondarySystemGroupedBackground))
    }

    private var photoAlbumsContent: some View {
        List {
            Section("Create New Album") {
                HStack(spacing: 10) {
                    TextField("Album name…", text: $newAlbumTitle)
                        .textInputAutocapitalization(.words)
                        .submitLabel(.done)
                        .onSubmit {
                            createAlbumAndAdd()
                        }

                    Button("Create") {
                        createAlbumAndAdd()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(newAlbumTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }

            Section("Existing Albums") {
                if viewModel.availablePhotoAlbums.isEmpty {
                    Text("No user albums yet — create one above.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(viewModel.availablePhotoAlbums) { album in
                        Button {
                            withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
                                viewModel.addPhotoItem(item, toAlbumID: album.id)
                            }
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "rectangle.stack")
                                    .foregroundStyle(Color.accentColor)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(album.title)
                                        .font(.body)
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)

                                    Text("\(album.assetCount) \(album.assetCount == 1 ? "item" : "items")")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }

                                Spacer()

                                if album.isRecent {
                                    Text("Recent")
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(Color.accentColor)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2.5)
                                        .background(Color.accentColor.opacity(0.12), in: Capsule())
                                }

                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    private var filesDestinationsContent: some View {
        let currentParentPath = item.url?.deletingLastPathComponent().standardizedFileURL.path
        let docsURL = iOSDeckViewModel.documentsFolderURL
        let recents = viewModel.recentMoveDestinations
            .filter { $0.standardizedFileURL.path != docsURL?.path }
            .prefix(3)

        return List {
            if let docsURL {
                Section("Quick Destination") {
                    let isCurrent = docsURL.path == currentParentPath
                    Button {
                        withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
                            viewModel.moveFileItem(item, to: docsURL)
                        }
                    } label: {
                        folderRowLabel(
                            title: "On My iPhone · Documents",
                            subtitle: nil,
                            isCurrent: isCurrent
                        )
                    }
                    .disabled(isCurrent)
                }
            }

            if !recents.isEmpty {
                Section("Recent Folders") {
                    ForEach(Array(recents), id: \.self) { folderURL in
                        let isCurrent = folderURL.standardizedFileURL.path == currentParentPath
                        Button {
                            withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
                                viewModel.moveFileItem(item, to: folderURL)
                            }
                        } label: {
                            folderRowLabel(
                                title: folderURL.lastPathComponent,
                                subtitle: folderURL.deletingLastPathComponent().lastPathComponent,
                                isCurrent: isCurrent
                            )
                        }
                        .disabled(isCurrent)
                    }
                }
            }

            Section {
                Button {
                    showFolderPicker = true
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "folder.badge.plus")
                            .foregroundStyle(Color.accentColor)
                        Text("Choose Folder…")
                            .font(.body.weight(.medium))
                            .foregroundStyle(.primary)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    private func folderRowLabel(title: String, subtitle: String?, isCurrent: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "folder.fill")
                .foregroundStyle(isCurrent ? Color.secondary : Color.accentColor)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body)
                    .foregroundStyle(isCurrent ? .tertiary : .primary)
                    .lineLimit(1)

                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }

            Spacer()

            if isCurrent {
                Text("Current")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private func createAlbumAndAdd() {
        let trimmed = newAlbumTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
            viewModel.createAlbumAndAddPhotoItem(item, albumTitle: trimmed)
        }
    }
}
