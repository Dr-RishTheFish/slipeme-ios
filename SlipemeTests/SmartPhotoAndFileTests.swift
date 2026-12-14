import Foundation
import Photos
import Testing
@testable import Slipeme_iOS

@Suite("Slipeme-iOS Smart Photo & File Scanner + ViewModel Tests")
struct SmartPhotoAndFileTests {

    // MARK: - Helpers

    private func makeTempFolder(prefix: String = "SlipemeiOSTests") throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func removeTempFolder(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
    }

    @discardableResult
    private func createFile(
        in folder: URL,
        name: String,
        content: String = "ios test payload",
        modifiedDate: Date? = nil
    ) throws -> URL {
        let fileURL = folder.appendingPathComponent(name)
        try Data(content.utf8).write(to: fileURL)
        if let modifiedDate {
            try FileManager.default.setAttributes(
                [.modificationDate: modifiedDate],
                ofItemAtPath: fileURL.path
            )
        }
        return fileURL
    }

    @discardableResult
    private func createDirectory(
        in folder: URL,
        name: String,
        childFiles: [String] = []
    ) throws -> URL {
        let dirURL = folder.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
        for child in childFiles {
            try createFile(in: dirURL, name: child)
        }
        return dirURL
    }

    private func makeIsolatedDefaults() -> (defaults: UserDefaults, suiteName: String) {
        let suiteName = "com.slipeme.ios.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        return (defaults, suiteName)
    }

    @MainActor
    private func waitForScanCompletion(_ viewModel: iOSDeckViewModel) async throws {
        for _ in 0..<200 {
            if !viewModel.isScanning {
                return
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        Issue.record("Timed out waiting for iOSDeckViewModel scan to complete")
    }

    // MARK: - PhotoLibraryScanner Tests

    @Test("PhotoLibraryScanner detects screenshots, large videos, rapid-fire similar clusters, and stale items")
    func photoLibraryAnalyzerSignalsClusteringAndSort() {
        let now = Date(timeIntervalSince1970: 1_750_000_000)
        let staleDate = now.addingTimeInterval(-40 * 86_400)
        let burstStart = now.addingTimeInterval(-3_600)

        let entries: [PhotoAssetEntry] = [
            PhotoAssetEntry(
                localIdentifier: "screenshot-1",
                filename: "IMG_0001.PNG",
                mediaType: .image,
                mediaSubtypes: [.photoScreenshot],
                creationDate: now.addingTimeInterval(-1_000),
                sizeBytes: 2_500_000
            ),
            PhotoAssetEntry(
                localIdentifier: "video-large-size",
                filename: "CLIP_0002.MOV",
                mediaType: .video,
                creationDate: now.addingTimeInterval(-500),
                duration: 25,
                sizeBytes: 60 * 1024 * 1024
            ),
            PhotoAssetEntry(
                localIdentifier: "video-long-duration",
                filename: "CLIP_0003.MP4",
                mediaType: .video,
                creationDate: now.addingTimeInterval(-400),
                duration: 75,
                sizeBytes: 12 * 1024 * 1024
            ),
            // Rapid-fire cluster of 3 shots within <= 3.0s each
            PhotoAssetEntry(
                localIdentifier: "burst-1",
                filename: "IMG_0010.HEIC",
                mediaType: .image,
                creationDate: burstStart,
                sizeBytes: 4_000_000
            ),
            PhotoAssetEntry(
                localIdentifier: "burst-2",
                filename: "IMG_0011.HEIC",
                mediaType: .image,
                creationDate: burstStart.addingTimeInterval(1.2),
                sizeBytes: 4_100_000
            ),
            PhotoAssetEntry(
                localIdentifier: "burst-3",
                filename: "IMG_0012.HEIC",
                mediaType: .image,
                creationDate: burstStart.addingTimeInterval(2.7),
                sizeBytes: 4_200_000
            ),
            // Standalone stale photo outside 3.0s burst window
            PhotoAssetEntry(
                localIdentifier: "stale-alone",
                filename: "IMG_0099.JPG",
                mediaType: .image,
                creationDate: staleDate,
                sizeBytes: 3_000_000
            )
        ]

        let items = PhotoLibraryScanner.analyzePhotoEntries(entries, now: now)
        let byID = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })

        #expect(byID["screenshot-1"]?.clutterSignals.contains(.screenshot) == true)
        #expect(byID["video-large-size"]?.clutterSignals.contains(.largeVideo) == true)
        #expect(byID["video-long-duration"]?.clutterSignals.contains(.largeVideo) == true)

        for id in ["burst-1", "burst-2", "burst-3"] {
            #expect(byID[id]?.clutterSignals.contains(.similarShot) == true)
            #expect(byID[id]?.similarClusterCount == 3)
        }

        #expect(byID["stale-alone"]?.clutterSignals == [.staleFile])
        #expect(byID["stale-alone"]?.similarClusterCount == 1)

        // Screenshot (35) sorts ahead of largeVideo (30), similarShot (25), and staleFile (10)
        #expect(items.first?.id == "screenshot-1")
        #expect(items.last?.id == "stale-alone")
    }

    // MARK: - FilesFolderScanner Tests

    @Test("FilesFolderScanner detects duplicates, paired archive folders, large, and stale files")
    func filesFolderScannerSignalsPairedArchiveAndPeek() throws {
        let now = Date(timeIntervalSince1970: 1_750_000_000)
        let staleDate = now.addingTimeInterval(-45 * 86_400)
        let folder = URL(fileURLWithPath: "/tmp/slipeme-ios-files", isDirectory: true)

        let entries = [
            iOSFileEntry(
                url: folder.appendingPathComponent("comparchfinalquestions.zip"),
                sizeBytes: 2_048,
                modifiedDate: now
            ),
            iOSFileEntry(
                url: folder.appendingPathComponent("comparchfinalquestions"),
                sizeBytes: 8_192,
                modifiedDate: now,
                isDirectory: true,
                folderPeekItems: ["q1.pdf", "q2.pdf", "q3.pdf", "q4.pdf", "q5.pdf"]
            ),
            iOSFileEntry(
                url: folder.appendingPathComponent("Report copy.pdf"),
                sizeBytes: 4_096,
                modifiedDate: now
            ),
            iOSFileEntry(
                url: folder.appendingPathComponent("Budget (1).xlsx"),
                sizeBytes: 4_096,
                modifiedDate: now
            ),
            iOSFileEntry(
                url: folder.appendingPathComponent("Export.tar"),
                sizeBytes: 120 * 1024 * 1024,
                modifiedDate: staleDate
            ),
            iOSFileEntry(
                url: folder.appendingPathComponent(".hidden"),
                sizeBytes: 500_000_000,
                modifiedDate: staleDate
            )
        ]

        let items = FilesFolderScanner.analyzeFileEntries(entries, now: now)
        let byTitle = Dictionary(uniqueKeysWithValues: items.map { ($0.title, $0) })

        #expect(byTitle[".hidden"] == nil)

        let pairedArchive = try #require(byTitle["comparchfinalquestions.zip"])
        #expect(pairedArchive.clutterSignals.contains(.archiveWithExtractedFolder))
        #expect(pairedArchive.pairedFolderName == "comparchfinalquestions")
        #expect(pairedArchive.pairedFolderURL?.lastPathComponent == "comparchfinalquestions")

        let extractedFolder = try #require(byTitle["comparchfinalquestions"])
        #expect(extractedFolder.isDirectory == true)
        #expect(extractedFolder.folderPeekItems.count == 4)

        #expect(byTitle["Report copy.pdf"]?.clutterSignals.contains(.duplicateName) == true)
        #expect(byTitle["Budget (1).xlsx"]?.clutterSignals.contains(.duplicateName) == true)

        let exportTar = try #require(byTitle["Export.tar"])
        #expect(exportTar.clutterSignals.contains(.largeFile))
        #expect(exportTar.clutterSignals.contains(.staleFile))
    }

    // MARK: - iOSDeckViewModel Swipe, Filter & Undo Tests

    @Test("iOSDeckViewModel handles filters, swipeLeft/Right/Up, undo, and restoreFromQueue")
    @MainActor
    func iOSDeckViewModelSwipeUndoRestoreAndFilters() {
        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let now = Date(timeIntervalSince1970: 1_750_000_000)
        let staleDate = now.addingTimeInterval(-45 * 86_400)
        let folder = URL(fileURLWithPath: "/tmp/slipeme-ios-vm-filter", isDirectory: true)

        let screenshot = CleanableItem(
            id: "photo-ss",
            sourceKind: .photos,
            title: "Screenshot",
            sizeBytes: 1_000,
            modifiedDate: now,
            clutterSignals: [.screenshot]
        )
        let largeVideo = CleanableItem(
            id: "photo-vid",
            sourceKind: .photos,
            title: "4K Clip",
            isVideo: true,
            duration: 90,
            sizeBytes: 80 * 1024 * 1024,
            modifiedDate: now,
            clutterSignals: [.largeVideo]
        )
        let similarPhoto = CleanableItem(
            id: "photo-sim",
            sourceKind: .photos,
            title: "Burst 1",
            similarClusterCount: 3,
            sizeBytes: 2_000,
            modifiedDate: now,
            clutterSignals: [.similarShot]
        )
        let duplicateFile = CleanableItem(
            id: "file-dup",
            sourceKind: .files,
            title: "Doc copy.pdf",
            url: folder.appendingPathComponent("Doc copy.pdf"),
            sizeBytes: 3_000,
            modifiedDate: now,
            clutterSignals: [.duplicateName]
        )
        let archiveFile = CleanableItem(
            id: "file-arc",
            sourceKind: .files,
            title: "Bundle.zip",
            url: folder.appendingPathComponent("Bundle.zip"),
            sizeBytes: 4_000,
            modifiedDate: staleDate,
            clutterSignals: [.archiveWithExtractedFolder, .staleFile],
            pairedFolderURL: folder.appendingPathComponent("Bundle"),
            pairedFolderName: "Bundle"
        )

        let store = iOSSessionStore(userDefaults: defaults)
        let viewModel = iOSDeckViewModel(sessionStore: store)
        viewModel.deck = [screenshot, largeVideo, similarPhoto, duplicateFile, archiveFile]

        #expect(viewModel.count(for: .all) == 5)
        #expect(viewModel.count(for: .screenshots) == 1)
        #expect(viewModel.count(for: .largeVideos) == 1)
        #expect(viewModel.count(for: .similar) == 1)
        #expect(viewModel.count(for: .duplicates) == 1)
        #expect(viewModel.count(for: .archives) == 1)
        #expect(viewModel.count(for: .stale) == 1)

        viewModel.activeFilter = .largeVideos
        #expect(viewModel.filteredDeck == [largeVideo])
        viewModel.activeFilter = .all

        // Swipe left, right, up and undo back in reverse
        viewModel.swipeLeft(screenshot)
        #expect(viewModel.stagedForTrash == [screenshot])
        #expect(viewModel.totalReclaimedBytes == screenshot.sizeBytes)
        #expect(viewModel.canUndo == true)

        viewModel.swipeRight(largeVideo)
        #expect(viewModel.keptItems == [largeVideo])
        #expect(store.isKept(largeVideo) == true)

        viewModel.swipeUp(similarPhoto)
        #expect(viewModel.skippedItems == [similarPhoto])

        viewModel.undo()
        #expect(viewModel.skippedItems.isEmpty)
        #expect(viewModel.deck.contains(similarPhoto))

        viewModel.undo()
        #expect(viewModel.keptItems.isEmpty)
        #expect(store.isKept(largeVideo) == false)
        #expect(viewModel.deck.contains(largeVideo))

        viewModel.undo()
        #expect(viewModel.stagedForTrash.isEmpty)
        #expect(viewModel.totalReclaimedBytes == 0)
        #expect(viewModel.canUndo == false)

        // Stage and restoreFromQueue
        viewModel.swipeLeft(screenshot)
        #expect(viewModel.stagedForTrash == [screenshot])
        viewModel.restoreFromQueue(screenshot)
        #expect(viewModel.stagedForTrash.isEmpty)
        #expect(viewModel.deck.first == screenshot)
    }

    // MARK: - Disk Pairwise Archive & Move + Undo Tests

    @Test("iOSDeckViewModel keeps paired folder, stages archive, moves files collision-safely, and undoes both")
    @MainActor
    func iOSDeckViewModelKeepPairedArchiveAndMoveFileWithUndo() async throws {
        let sourceFolder = try makeTempFolder(prefix: "SlipemeiOSSrc")
        let destFolder = try makeTempFolder(prefix: "SlipemeiOSDst")
        defer {
            removeTempFolder(sourceFolder)
            removeTempFolder(destFolder)
        }

        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let now = Date(timeIntervalSince1970: 1_750_000_000)
        try createFile(in: sourceFolder, name: "comparchfinalquestions.zip", content: "zip-bytes", modifiedDate: now)
        try createDirectory(in: sourceFolder, name: "comparchfinalquestions", childFiles: ["exam.pdf"])
        let notesURL = try createFile(in: sourceFolder, name: "Notes.txt", content: "fresh notes", modifiedDate: now)
        // Seed destination with colliding filename to verify "Notes 2.txt"
        try createFile(in: destFolder, name: "Notes.txt", content: "existing", modifiedDate: now)

        let store = iOSSessionStore(userDefaults: defaults)
        let viewModel = iOSDeckViewModel(sessionStore: store)
        viewModel.loadFilesFolder(sourceFolder)
        try await waitForScanCompletion(viewModel)

        #expect(viewModel.deck.count == 3)
        let archiveItem = try #require(viewModel.deck.first { $0.title == "comparchfinalquestions.zip" })
        let folderItem = try #require(viewModel.deck.first { $0.title == "comparchfinalquestions" })

        viewModel.keepPairedFolderAndStageArchive(archiveItem)
        #expect(viewModel.stagedForTrash == [archiveItem])
        #expect(viewModel.keptItems == [folderItem])
        #expect(store.isKept(folderItem, inFolder: sourceFolder) == true)
        #expect(viewModel.deck.map(\.title) == ["Notes.txt"])

        viewModel.undo()
        #expect(viewModel.stagedForTrash.isEmpty)
        #expect(viewModel.keptItems.isEmpty)
        #expect(store.isKept(folderItem, inFolder: sourceFolder) == false)
        #expect(viewModel.deck.count == 3)

        // Move Notes.txt with collision-safe naming and undo back
        let notesItem = try #require(viewModel.deck.first { $0.title == "Notes.txt" })
        let notesOriginalIndex = try #require(viewModel.deck.firstIndex(of: notesItem))
        viewModel.moveFileItem(notesItem, to: destFolder)

        let collidedTarget = destFolder.appendingPathComponent("Notes 2.txt")
        #expect(!FileManager.default.fileExists(atPath: notesURL.path))
        #expect(FileManager.default.fileExists(atPath: collidedTarget.path))
        #expect(viewModel.movedItems == [notesItem])
        #expect(viewModel.recentMoveDestinations.map(\.path) == [destFolder.standardizedFileURL.path])

        viewModel.undo()
        #expect(FileManager.default.fileExists(atPath: notesURL.path))
        #expect(!FileManager.default.fileExists(atPath: collidedTarget.path))
        #expect(viewModel.movedItems.isEmpty)
        #expect(viewModel.deck[notesOriginalIndex] == notesItem)
    }
}
