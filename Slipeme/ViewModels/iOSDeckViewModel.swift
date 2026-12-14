import Foundation
import Observation
import Photos

/// Lightweight, thread-safe summary of a user Photo album available for Quick Sort.
public struct PhotoAlbumSummary: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let assetCount: Int
    public let isRecent: Bool

    public init(id: String, title: String, assetCount: Int, isRecent: Bool = false) {
        self.id = id
        self.title = title
        self.assetCount = max(0, assetCount)
        self.isRecent = isRecent
    }
}

@MainActor
@Observable
public final class iOSDeckViewModel {
    private enum SwipeAction {
        case left(item: CleanableItem, originalIndex: Int)
        case right(item: CleanableItem, originalIndex: Int)
        case up(item: CleanableItem, originalIndex: Int)
        case moved(item: CleanableItem, movedURL: URL, originalIndex: Int)
        case addedToAlbum(item: CleanableItem, albumID: String, originalIndex: Int)
        case pairedArchive(archive: CleanableItem, archiveIndex: Int, keptFolder: CleanableItem?, folderIndex: Int?)

        var primaryItemID: String {
            switch self {
            case .left(let item, _),
                 .right(let item, _),
                 .up(let item, _),
                 .moved(let item, _, _),
                 .addedToAlbum(let item, _, _):
                return item.id
            case .pairedArchive(let archive, _, _, _):
                return archive.id
            }
        }
    }

    private enum PhotoSortError: LocalizedError {
        case missingAssetIdentifier
        case assetOrAlbumUnavailable
        case emptyAlbumTitle

        var errorDescription: String? {
            switch self {
            case .missingAssetIdentifier:
                return "This item is not backed by a Photo Library asset."
            case .assetOrAlbumUnavailable:
                return "The selected photo or album is no longer available."
            case .emptyAlbumTitle:
                return "Please enter an album name."
            }
        }
    }

    private final class SecurityScopedAccess: @unchecked Sendable {
        let url: URL
        private let didStartAccess: Bool

        init(url: URL) {
            self.url = url
            self.didStartAccess = url.startAccessingSecurityScopedResource()
        }

        deinit {
            if didStartAccess {
                url.stopAccessingSecurityScopedResource()
            }
        }
    }

    private final class AlbumIdentifierBox: @unchecked Sendable {
        private let lock = NSLock()
        private var storedID: String?

        var id: String? {
            get { lock.withLock { storedID } }
            set { lock.withLock { storedID = newValue } }
        }
    }

    public var sourceKind: CleanableSourceKind = .photos
    public var selectedFolderURL: URL?
    public var photoAuthorizationStatus: PHAuthorizationStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    public var deck: [CleanableItem] = []
    public var activeFilter: iOSDeckFilter = .all
    public var keptItems: [CleanableItem] = []
    public var stagedForTrash: [CleanableItem] = []
    public var skippedItems: [CleanableItem] = []
    public var movedItems: [CleanableItem] = []
    public var totalScannedCount: Int = 0
    public var isScanning: Bool = false
    public var isCommittingTrash: Bool = false
    public var lastError: String?
    public var showTrashQueue: Bool = false
    public var showQuickSortSheet: Bool = false
    public var quickLookURL: URL?
    public var availablePhotoAlbums: [PhotoAlbumSummary] = []

    private let sessionStore: iOSSessionStore
    private var history: [SwipeAction] = []
    private var scanTask: Task<Void, Never>?
    private var activeScanID = UUID()
    private var sessionStoreRevision: Int = 0
    private var activeSecurityScope: SecurityScopedAccess?

    public init(sessionStore: iOSSessionStore = iOSSessionStore()) {
        self.sessionStore = sessionStore
    }

    // MARK: - Derived State

    public var filteredDeck: [CleanableItem] {
        guard activeFilter != .all else { return deck }
        return deck.filter { activeFilter.matches($0) }
    }

    public func count(for filter: iOSDeckFilter) -> Int {
        guard filter != .all else { return deck.count }
        return deck.reduce(into: 0) { count, item in
            if filter.matches(item) {
                count += 1
            }
        }
    }

    public var recentMoveDestinations: [URL] {
        _ = sessionStoreRevision
        return sessionStore.recentMoveFolders()
    }

    public var canUndo: Bool {
        !history.isEmpty
    }

    public var totalReclaimedBytes: Int64 {
        stagedForTrash.reduce(0) { $0 + max(0, $1.sizeBytes) }
    }

    public var totalReviewedAndPendingBytes: Int64 {
        let allItems = deck + keptItems + stagedForTrash + skippedItems + movedItems
        return allItems.reduce(0) { $0 + max(0, $1.sizeBytes) }
    }

    public var reclaimedFraction: Double {
        let total = totalReviewedAndPendingBytes
        guard total > 0 else { return 0 }
        return min(1.0, max(0.0, Double(totalReclaimedBytes) / Double(total)))
    }

    public var formattedReclaimedSize: String {
        ByteCountFormatter.string(fromByteCount: max(0, totalReclaimedBytes), countStyle: .file)
    }

    public var progressText: String {
        if isScanning {
            return "Scanning…"
        }

        let reviewedCount = keptItems.count + stagedForTrash.count + skippedItems.count + movedItems.count
        let activeTotal = reviewedCount + deck.count

        if sourceKind == .files && selectedFolderURL == nil && activeTotal == 0 {
            return ""
        }

        if activeTotal == 0 {
            let rememberedCount = keptInSessionMemoryCount
            if rememberedCount > 0 {
                return "All caught up · \(rememberedCount) kept"
            }
            return sourceKind == .photos ? "No photos to review" : "Folder is empty"
        }

        return "\(reviewedCount) / \(activeTotal) reviewed"
    }

    public var keptInSessionMemoryCount: Int {
        _ = sessionStoreRevision
        return sessionStore.keptCount(for: sourceKind, folderURL: selectedFolderURL)
    }

    /// Returns the app's local Documents directory for Quick Sort destination suggestions.
    nonisolated public static var documentsFolderURL: URL? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?.standardizedFileURL
    }

    // MARK: - Loading Sources

    /// Requests Photo Library authorization if needed, scans photos/videos, and loads user albums.
    public func loadPhotoLibrary() {
        scanTask?.cancel()

        let scanID = UUID()
        activeScanID = scanID
        activeSecurityScope = nil

        sourceKind = .photos
        resetSessionArraysForNewLoad()
        isScanning = true
        sessionStoreRevision &+= 1

        let store = sessionStore

        scanTask = Task { [weak self] in
            let status = await PhotoLibraryScanner.requestAuthorizationIfNeeded()
            guard let self, !Task.isCancelled, self.activeScanID == scanID else { return }
            self.photoAuthorizationStatus = status

            guard status == .authorized || status == .limited else {
                self.deck = []
                self.availablePhotoAlbums = []
                self.totalScannedCount = 0
                self.isScanning = false
                return
            }

            let scanned = await PhotoLibraryScanner.scanLibrary(now: .now)
            guard !Task.isCancelled, self.activeScanID == scanID else { return }

            let recentAlbumIDs = store.recentPhotoAlbumIDs()
            let albums = await Task.detached(priority: .userInitiated) {
                Self.fetchAvailablePhotoAlbums(recentIDs: recentAlbumIDs)
            }.value

            guard !Task.isCancelled, self.activeScanID == scanID else { return }
            let unkept = scanned.filter { !store.isKept($0) }

            self.totalScannedCount = scanned.count
            self.deck = unkept
            self.availablePhotoAlbums = albums
            self.isScanning = false
            self.sessionStoreRevision &+= 1
        }
    }

    /// Scans a folder from the iOS Files picker, preserving security-scoped access while active.
    public func loadFilesFolder(_ url: URL) {
        scanTask?.cancel()

        let scanID = UUID()
        activeScanID = scanID
        let scope = SecurityScopedAccess(url: url)
        activeSecurityScope = scope
        let standardizedURL = url.standardizedFileURL

        sourceKind = .files
        selectedFolderURL = standardizedURL
        resetSessionArraysForNewLoad()
        isScanning = true
        sessionStoreRevision &+= 1

        let store = sessionStore

        scanTask = Task { [weak self] in
            do {
                let result = try await Task.detached(priority: .userInitiated) {
                    let analyzed = try FilesFolderScanner.scanFolder(at: standardizedURL)
                    let unkept = analyzed.filter { !store.isKept($0, inFolder: standardizedURL) }
                    return (total: analyzed.count, deck: unkept)
                }.value

                guard let self, !Task.isCancelled, self.activeScanID == scanID else { return }
                self.totalScannedCount = result.total
                self.deck = result.deck
                self.isScanning = false
                self.sessionStoreRevision &+= 1
            } catch is CancellationError {
                // Superseded by a newer folder or source selection.
            } catch {
                guard let self, !Task.isCancelled, self.activeScanID == scanID else { return }
                self.lastError = error.localizedDescription
                self.isScanning = false
            }
        }
    }

    // MARK: - Triage Actions

    /// Stages the item for Trash / Recently Deleted (swipe left).
    public func swipeLeft(_ item: CleanableItem) {
        guard let index = deck.firstIndex(where: { $0.id == item.id }) else { return }
        deck.remove(at: index)
        if !stagedForTrash.contains(where: { $0.id == item.id }) {
            stagedForTrash.append(item)
        }
        history.append(.left(item: item, originalIndex: index))
        syncQuickLookAfterDeckChange(swipedItem: item)
    }

    /// Marks the item as kept and persists its signature for the current source (swipe right).
    public func swipeRight(_ item: CleanableItem) {
        guard let index = deck.firstIndex(where: { $0.id == item.id }) else { return }
        deck.remove(at: index)
        if !keptItems.contains(where: { $0.id == item.id }) {
            keptItems.append(item)
        }
        sessionStore.markKept(item, inFolder: folderScope(for: item))
        sessionStoreRevision &+= 1
        history.append(.right(item: item, originalIndex: index))
        syncQuickLookAfterDeckChange(swipedItem: item)
    }

    /// Skips the item for this session without remembering it as kept (swipe up).
    public func swipeUp(_ item: CleanableItem) {
        guard let index = deck.firstIndex(where: { $0.id == item.id }) else { return }
        deck.remove(at: index)
        if !skippedItems.contains(where: { $0.id == item.id }) {
            skippedItems.append(item)
        }
        history.append(.up(item: item, originalIndex: index))
        syncQuickLookAfterDeckChange(swipedItem: item)
    }

    /// Marks the paired extracted folder as kept (if in deck) and stages the archive for Trash as one undoable action.
    public func keepPairedFolderAndStageArchive(_ archiveItem: CleanableItem) {
        guard let archiveIndex = deck.firstIndex(where: { $0.id == archiveItem.id }) else { return }

        var keptFolder: CleanableItem?
        var folderIndex: Int?

        if let pairedURL = archiveItem.pairedFolderURL?.standardizedFileURL,
           let matchedIndex = deck.firstIndex(where: {
               $0.url?.standardizedFileURL == pairedURL && $0.id != archiveItem.id
           }) {
            keptFolder = deck[matchedIndex]
            folderIndex = matchedIndex
        }

        if let matchedFolder = keptFolder, let matchedIndex = folderIndex {
            if matchedIndex > archiveIndex {
                deck.remove(at: matchedIndex)
                deck.remove(at: archiveIndex)
            } else {
                deck.remove(at: archiveIndex)
                deck.remove(at: matchedIndex)
            }

            if !keptItems.contains(where: { $0.id == matchedFolder.id }) {
                keptItems.append(matchedFolder)
            }
            sessionStore.markKept(matchedFolder, inFolder: folderScope(for: matchedFolder))
            sessionStoreRevision &+= 1
        } else {
            deck.remove(at: archiveIndex)
        }

        if !stagedForTrash.contains(where: { $0.id == archiveItem.id }) {
            stagedForTrash.append(archiveItem)
        }

        history.append(
            .pairedArchive(
                archive: archiveItem,
                archiveIndex: archiveIndex,
                keptFolder: keptFolder,
                folderIndex: folderIndex
            )
        )
        syncQuickLookAfterDeckChange(swipedItem: archiveItem)
    }

    /// Moves a Files item into `destinationFolder` with collision-safe naming and records a reversible undo action.
    public func moveFileItem(_ item: CleanableItem, to destinationFolder: URL) {
        guard item.sourceKind == .files,
              let sourceURL = item.url,
              let index = deck.firstIndex(where: { $0.id == item.id }) else {
            return
        }

        let destScope = SecurityScopedAccess(url: destinationFolder)
        _ = destScope

        let standardizedDestination = destinationFolder.standardizedFileURL
        if sourceURL.deletingLastPathComponent().standardizedFileURL == standardizedDestination {
            showQuickSortSheet = false
            return
        }
        if item.isDirectory {
            let sourcePath = sourceURL.standardizedFileURL.path
            let destPath = standardizedDestination.path
            if destPath == sourcePath || destPath.hasPrefix(sourcePath + "/") {
                lastError = "Cannot move a folder into itself."
                return
            }
        }

        let targetURL = Self.collisionSafeDestinationURL(
            for: sourceURL,
            in: standardizedDestination,
            isDirectory: item.isDirectory
        )

        do {
            try FileManager.default.moveItem(at: sourceURL, to: targetURL)
            deck.remove(at: index)
            if !movedItems.contains(where: { $0.id == item.id }) {
                movedItems.append(item)
            }

            if !Self.isBuiltInMoveDestination(standardizedDestination) {
                sessionStore.recordMoveFolder(standardizedDestination)
                sessionStoreRevision &+= 1
            }

            history.append(.moved(item: item, movedURL: targetURL, originalIndex: index))
            lastError = nil
            showQuickSortSheet = false
            syncQuickLookAfterDeckChange(swipedItem: item)
        } catch {
            lastError = error.localizedDescription
        }
    }

    /// Adds a Photo Library item to an existing album, advances the deck, and records a reversible undo action.
    public func addPhotoItem(_ item: CleanableItem, toAlbumID albumID: String) {
        guard item.sourceKind == .photos,
              let assetID = item.phAssetLocalIdentifier,
              !assetID.isEmpty else {
            lastError = PhotoSortError.missingAssetIdentifier.localizedDescription
            return
        }

        Task { [weak self] in
            do {
                try await Self.addPhotoAsset(assetID, toAlbumID: albumID)
                guard let self else { return }
                await self.finishAlbumAddition(item: item, albumID: albumID)
            } catch {
                guard let self else { return }
                self.lastError = error.localizedDescription
            }
        }
    }

    /// Creates a new Photo album with `albumTitle`, adds `item` to it, and updates `availablePhotoAlbums`.
    public func createAlbumAndAddPhotoItem(_ item: CleanableItem, albumTitle: String) {
        let trimmedTitle = albumTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else {
            lastError = PhotoSortError.emptyAlbumTitle.localizedDescription
            return
        }
        guard item.sourceKind == .photos,
              let assetID = item.phAssetLocalIdentifier,
              !assetID.isEmpty else {
            lastError = PhotoSortError.missingAssetIdentifier.localizedDescription
            return
        }

        Task { [weak self] in
            do {
                let createdAlbumID = try await Self.createPhotoAlbum(titled: trimmedTitle, addingAssetID: assetID)
                guard let self else { return }
                await self.finishAlbumAddition(item: item, albumID: createdAlbumID)
            } catch {
                guard let self else { return }
                self.lastError = error.localizedDescription
            }
        }
    }

    /// Reverts the most recent triage, move, album addition, or paired archive action.
    public func undo() {
        guard let action = history.popLast() else { return }

        switch action {
        case .left(let removed, let originalIndex):
            stagedForTrash.removeAll { $0.id == removed.id }
            insertBackIntoDeck(removed, preferredIndex: originalIndex)

        case .right(let kept, let originalIndex):
            keptItems.removeAll { $0.id == kept.id }
            sessionStore.unmarkKept(kept, inFolder: folderScope(for: kept))
            sessionStoreRevision &+= 1
            insertBackIntoDeck(kept, preferredIndex: originalIndex)

        case .up(let skipped, let originalIndex):
            skippedItems.removeAll { $0.id == skipped.id }
            insertBackIntoDeck(skipped, preferredIndex: originalIndex)

        case .moved(let item, let movedURL, let originalIndex):
            guard let originalURL = item.url else { return }
            let destScope = SecurityScopedAccess(url: movedURL.deletingLastPathComponent())
            _ = destScope
            do {
                try FileManager.default.moveItem(at: movedURL, to: originalURL)
                movedItems.removeAll { $0.id == item.id }
                lastError = nil
                insertBackIntoDeck(item, preferredIndex: originalIndex)
            } catch {
                lastError = error.localizedDescription
            }

        case .addedToAlbum(let item, let albumID, let originalIndex):
            movedItems.removeAll { $0.id == item.id }
            sessionStore.unmarkKept(item)
            sessionStoreRevision &+= 1
            insertBackIntoDeck(item, preferredIndex: originalIndex)

            if let assetID = item.phAssetLocalIdentifier {
                Task { [weak self] in
                    do {
                        try await Self.removePhotoAsset(assetID, fromAlbumID: albumID)
                    } catch {
                        guard let self else { return }
                        self.lastError = error.localizedDescription
                    }
                }
            }

        case .pairedArchive(let archive, let archiveIndex, let keptFolder, let folderIndex):
            stagedForTrash.removeAll { $0.id == archive.id }
            if let folder = keptFolder {
                keptItems.removeAll { $0.id == folder.id }
                sessionStore.unmarkKept(folder, inFolder: folderScope(for: folder))
                sessionStoreRevision &+= 1
            }

            if let folder = keptFolder, let folderIndex {
                if folderIndex < archiveIndex {
                    insertBackIntoDeck(folder, preferredIndex: folderIndex)
                    insertBackIntoDeck(archive, preferredIndex: archiveIndex)
                } else {
                    insertBackIntoDeck(archive, preferredIndex: archiveIndex)
                    insertBackIntoDeck(folder, preferredIndex: folderIndex)
                }
            } else {
                insertBackIntoDeck(archive, preferredIndex: archiveIndex)
            }
        }

        if quickLookURL != nil {
            quickLookURL = filteredDeck.first?.url
        }
    }

    /// Removes an item from the trash queue and places it back on top of the deck.
    public func restoreFromQueue(_ item: CleanableItem) {
        guard let trashIndex = stagedForTrash.firstIndex(where: { $0.id == item.id }) else { return }
        stagedForTrash.remove(at: trashIndex)
        history.removeAll { $0.primaryItemID == item.id }

        if !deck.contains(where: { $0.id == item.id }) {
            deck.insert(item, at: 0)
        }

        if quickLookURL != nil {
            quickLookURL = filteredDeck.first?.url
        }
    }

    /// Deletes staged PhotoKit assets (`PHAssetChangeRequest.deleteAssets`) and trashes staged Files (`FileManager.trashItem`).
    public func commitTrash() {
        guard !isCommittingTrash, !stagedForTrash.isEmpty else { return }

        isCommittingTrash = true
        lastError = nil

        let itemsToTrash = stagedForTrash
        let photoItems = itemsToTrash.filter { $0.sourceKind == .photos && $0.phAssetLocalIdentifier != nil }
        let fileItems = itemsToTrash.filter { $0.sourceKind == .files && $0.url != nil }

        Task { [weak self] in
            var trashedIDs: Set<String> = []
            var failures: [String] = []

            if !photoItems.isEmpty {
                let photoIdentifiers = photoItems.compactMap(\.phAssetLocalIdentifier)
                do {
                    _ = try await Self.deletePhotoAssets(withLocalIdentifiers: photoIdentifiers)
                    for item in photoItems {
                        trashedIDs.insert(item.id)
                    }
                } catch {
                    failures.append("Photos: \(error.localizedDescription)")
                }
            }

            if !fileItems.isEmpty {
                let fileOutcome = await Task.detached(priority: .userInitiated) {
                    var succeeded: Set<String> = []
                    var fileErrors: [String] = []

                    for item in fileItems {
                        guard let fileURL = item.url else { continue }
                        let scope = SecurityScopedAccess(url: fileURL)
                        _ = scope
                        do {
                            try FileManager.default.trashItem(at: fileURL, resultingItemURL: nil)
                            succeeded.insert(item.id)
                        } catch {
                            fileErrors.append("\(item.title): \(error.localizedDescription)")
                        }
                    }

                    return (succeeded: succeeded, errors: fileErrors)
                }.value

                trashedIDs.formUnion(fileOutcome.succeeded)
                failures.append(contentsOf: fileOutcome.errors)
            }

            guard let self else { return }
            self.stagedForTrash.removeAll { trashedIDs.contains($0.id) }
            self.history.removeAll { action in
                switch action {
                case .left(let item, _), .pairedArchive(let item, _, _, _):
                    return trashedIDs.contains(item.id)
                default:
                    return false
                }
            }

            if failures.isEmpty {
                self.showTrashQueue = false
            } else {
                self.lastError = failures.joined(separator: "\n")
            }

            self.isCommittingTrash = false
        }
    }

    /// Clears remembered kept signatures for the active source (Photos library or selected folder) and reloads into the deck.
    public func resetKeptForCurrentSource() {
        scanTask?.cancel()

        switch sourceKind {
        case .photos:
            sessionStore.resetPhotos()
        case .files:
            guard let folderURL = selectedFolderURL else { return }
            sessionStore.resetFolder(folderURL)
        }
        sessionStoreRevision &+= 1

        keptItems = []
        history.removeAll { action in
            switch action {
            case .right, .pairedArchive:
                return true
            default:
                return false
            }
        }

        let excludedIDs = Set(stagedForTrash.map(\.id))
            .union(skippedItems.map(\.id))
            .union(movedItems.map(\.id))
        let scanID = UUID()
        activeScanID = scanID
        isScanning = true
        lastError = nil

        switch sourceKind {
        case .photos:
            scanTask = Task { [weak self] in
                let status = await PhotoLibraryScanner.requestAuthorizationIfNeeded()
                guard let self, !Task.isCancelled, self.activeScanID == scanID else { return }
                self.photoAuthorizationStatus = status
                guard status == .authorized || status == .limited else {
                    self.deck = []
                    self.totalScannedCount = 0
                    self.isScanning = false
                    return
                }
                let analyzed = await PhotoLibraryScanner.scanLibrary(now: .now)
                guard !Task.isCancelled, self.activeScanID == scanID else { return }
                self.totalScannedCount = analyzed.count
                self.deck = analyzed.filter { !excludedIDs.contains($0.id) }
                self.isScanning = false
            }

        case .files:
            guard let folderURL = selectedFolderURL else {
                isScanning = false
                return
            }
            scanTask = Task { [weak self] in
                do {
                    let analyzed = try await Task.detached(priority: .userInitiated) {
                        try FilesFolderScanner.scanFolder(at: folderURL)
                    }.value
                    guard let self, !Task.isCancelled, self.activeScanID == scanID else { return }
                    self.totalScannedCount = analyzed.count
                    self.deck = analyzed.filter { !excludedIDs.contains($0.id) }
                    self.isScanning = false
                    if self.quickLookURL != nil {
                        self.quickLookURL = self.filteredDeck.first?.url
                    }
                } catch is CancellationError {
                    // Superseded by a newer folder load.
                } catch {
                    guard let self, !Task.isCancelled, self.activeScanID == scanID else { return }
                    self.lastError = error.localizedDescription
                    self.isScanning = false
                }
            }
        }
    }

    // MARK: - Helpers

    private func resetSessionArraysForNewLoad() {
        deck = []
        activeFilter = .all
        keptItems = []
        stagedForTrash = []
        skippedItems = []
        movedItems = []
        history = []
        totalScannedCount = 0
        lastError = nil
        showQuickSortSheet = false
        quickLookURL = nil
    }

    private func folderScope(for item: CleanableItem) -> URL? {
        guard item.sourceKind == .files else { return nil }
        return selectedFolderURL ?? item.url?.deletingLastPathComponent()
    }

    private func insertBackIntoDeck(_ item: CleanableItem, preferredIndex: Int) {
        guard !deck.contains(where: { $0.id == item.id }) else { return }
        let safeIndex = min(max(0, preferredIndex), deck.count)
        deck.insert(item, at: safeIndex)
    }

    private func syncQuickLookAfterDeckChange(swipedItem: CleanableItem) {
        if let currentQuickLook = quickLookURL, currentQuickLook == swipedItem.url {
            quickLookURL = filteredDeck.first?.url
        }
    }

    private func finishAlbumAddition(item: CleanableItem, albumID: String?) async {
        let originalIndex = deck.firstIndex(where: { $0.id == item.id }) ?? 0
        if let existingIndex = deck.firstIndex(where: { $0.id == item.id }) {
            deck.remove(at: existingIndex)
        }
        if !movedItems.contains(where: { $0.id == item.id }) {
            movedItems.append(item)
        }

        sessionStore.markKept(item)
        if let albumID {
            sessionStore.recordPhotoAlbumID(albumID)
            history.append(.addedToAlbum(item: item, albumID: albumID, originalIndex: originalIndex))
        }
        sessionStoreRevision &+= 1
        lastError = nil
        showQuickSortSheet = false
        syncQuickLookAfterDeckChange(swipedItem: item)

        let recentIDs = sessionStore.recentPhotoAlbumIDs()
        let refreshedAlbums = await Task.detached(priority: .userInitiated) {
            Self.fetchAvailablePhotoAlbums(recentIDs: recentIDs)
        }.value
        availablePhotoAlbums = refreshedAlbums
    }

    nonisolated private static func fetchAvailablePhotoAlbums(recentIDs: [String]) -> [PhotoAlbumSummary] {
        let recentIndex = Dictionary(uniqueKeysWithValues: recentIDs.enumerated().map { ($0.element, $0.offset) })
        let collections = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: nil)
        var albums: [PhotoAlbumSummary] = []
        albums.reserveCapacity(collections.count)

        collections.enumerateObjects { collection, _, _ in
            guard collection.canPerform(.addContent) else { return }
            let rawTitle = collection.localizedTitle?.trimmingCharacters(in: .whitespacesAndNewlines)
            let title = (rawTitle?.isEmpty == false) ? rawTitle! : "Untitled Album"
            let estimated = collection.estimatedAssetCount
            let assetCount: Int
            if estimated == NSNotFound {
                assetCount = PHAsset.fetchAssets(in: collection, options: nil).count
            } else {
                assetCount = estimated
            }

            albums.append(
                PhotoAlbumSummary(
                    id: collection.localIdentifier,
                    title: title,
                    assetCount: max(0, assetCount),
                    isRecent: recentIndex[collection.localIdentifier] != nil
                )
            )
        }

        return albums.sorted { lhs, rhs in
            let lhsRank = recentIndex[lhs.id] ?? Int.max
            let rhsRank = recentIndex[rhs.id] ?? Int.max
            if lhsRank != rhsRank {
                return lhsRank < rhsRank
            }
            let titleOrder = lhs.title.localizedCaseInsensitiveCompare(rhs.title)
            if titleOrder != .orderedSame {
                return titleOrder == .orderedAscending
            }
            return lhs.id < rhs.id
        }
    }

    private static func collisionSafeDestinationURL(
        for sourceURL: URL,
        in destinationFolder: URL,
        isDirectory: Bool
    ) -> URL {
        let fileManager = FileManager.default
        let originalName = sourceURL.lastPathComponent
        let initialCandidate = destinationFolder.appendingPathComponent(originalName)
        if !fileManager.fileExists(atPath: initialCandidate.path) {
            return initialCandidate
        }

        let ext = sourceURL.pathExtension
        let hasCompoundTarGz = !isDirectory && originalName.lowercased().hasSuffix(".tar.gz") && originalName.count > 7
        let stem: String
        let suffixWithDot: String

        if hasCompoundTarGz {
            stem = String(originalName.dropLast(7))
            suffixWithDot = String(originalName.suffix(7))
        } else if !isDirectory && !ext.isEmpty {
            stem = sourceURL.deletingPathExtension().lastPathComponent
            suffixWithDot = ".\(ext)"
        } else {
            stem = originalName
            suffixWithDot = ""
        }

        var counter = 2
        while true {
            let candidateName = "\(stem) \(counter)\(suffixWithDot)"
            let candidateURL = destinationFolder.appendingPathComponent(candidateName)
            if !fileManager.fileExists(atPath: candidateURL.path) {
                return candidateURL
            }
            counter += 1
        }
    }

    private static func isBuiltInMoveDestination(_ folderURL: URL) -> Bool {
        let targetPath = folderURL.standardizedFileURL.path
        if let docsURL = documentsFolderURL, docsURL.path == targetPath {
            return true
        }
        return false
    }

    // MARK: - Nonisolated PhotoKit Mutations

    /// Runs PhotoKit change blocks completely off `@MainActor` so Swift 6 concurrency does not assert main-queue isolation on PhotoKit's background transaction queue.
    nonisolated private static func deletePhotoAssets(withLocalIdentifiers identifiers: [String]) async throws -> Bool {
        guard !identifiers.isEmpty else { return false }
        return try await Task.detached(priority: .userInitiated) {
            let assetsToDelete = PHAsset.fetchAssets(withLocalIdentifiers: identifiers, options: nil)
            guard assetsToDelete.count > 0 else { return false }
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.deleteAssets(assetsToDelete)
            }
            return true
        }.value
    }

    nonisolated private static func addPhotoAsset(_ assetID: String, toAlbumID albumID: String) async throws {
        try await Task.detached(priority: .userInitiated) {
            let assetFetch = PHAsset.fetchAssets(withLocalIdentifiers: [assetID], options: nil)
            let albumFetch = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [albumID], options: nil)
            guard let asset = assetFetch.firstObject,
                  let album = albumFetch.firstObject else {
                throw PhotoSortError.assetOrAlbumUnavailable
            }

            try await PHPhotoLibrary.shared().performChanges {
                guard let changeRequest = PHAssetCollectionChangeRequest(for: album) else { return }
                changeRequest.addAssets([asset] as NSArray)
            }
        }.value
    }

    nonisolated private static func createPhotoAlbum(titled title: String, addingAssetID assetID: String) async throws -> String? {
        try await Task.detached(priority: .userInitiated) {
            let assetFetch = PHAsset.fetchAssets(withLocalIdentifiers: [assetID], options: nil)
            guard let asset = assetFetch.firstObject else {
                throw PhotoSortError.assetOrAlbumUnavailable
            }

            let albumIDBox = AlbumIdentifierBox()
            try await PHPhotoLibrary.shared().performChanges {
                let createRequest = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: title)
                let placeholder = createRequest.placeholderForCreatedAssetCollection
                albumIDBox.id = placeholder.localIdentifier
                createRequest.addAssets([asset] as NSArray)
            }
            return albumIDBox.id
        }.value
    }

    nonisolated private static func removePhotoAsset(_ assetID: String, fromAlbumID albumID: String) async throws {
        try await Task.detached(priority: .userInitiated) {
            let assetFetch = PHAsset.fetchAssets(withLocalIdentifiers: [assetID], options: nil)
            let albumFetch = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [albumID], options: nil)
            guard let asset = assetFetch.firstObject,
                  let album = albumFetch.firstObject else {
                return
            }

            try await PHPhotoLibrary.shared().performChanges {
                guard let changeRequest = PHAssetCollectionChangeRequest(for: album) else { return }
                changeRequest.removeAssets([asset] as NSArray)
            }
        }.value
    }
}
