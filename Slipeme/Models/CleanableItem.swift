import Foundation

/// Identifies which library or storage source a cleanable item came from.
public enum CleanableSourceKind: String, Sendable, Equatable, Hashable, CaseIterable, Identifiable {
    case photos
    case files

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .photos:
            return "Photos"
        case .files:
            return "Files"
        }
    }

    public var symbolName: String {
        switch self {
        case .photos:
            return "photo.on.rectangle.angled"
        case .files:
            return "folder"
        }
    }
}

/// Signals indicating why a photo, video, file, or folder may be a good candidate for cleanup.
public enum iOSClutterSignal: String, Hashable, Identifiable, Sendable, CaseIterable {
    case screenshot
    case largeVideo
    case similarShot
    case duplicateName
    case archiveWithExtractedFolder
    case largeFile
    case staleFile

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .screenshot:
            return "Screenshot"
        case .largeVideo:
            return "Large Video"
        case .similarShot:
            return "Similar Shot"
        case .duplicateName:
            return "Duplicate copy"
        case .archiveWithExtractedFolder:
            return "Archive · folder exists"
        case .largeFile:
            return "Large"
        case .staleFile:
            return "Stale"
        }
    }

    public var symbolName: String {
        switch self {
        case .screenshot:
            return "camera.viewfinder"
        case .largeVideo:
            return "video"
        case .similarShot:
            return "square.on.square"
        case .duplicateName:
            return "doc.on.doc"
        case .archiveWithExtractedFolder:
            return "archivebox"
        case .largeFile:
            return "externaldrive"
        case .staleFile:
            return "clock"
        }
    }

    /// Priority weight used to surface likely clutter near the top of the swipe deck.
    public var weight: Int {
        switch self {
        case .archiveWithExtractedFolder:
            return 40
        case .screenshot:
            return 35
        case .largeVideo:
            return 30
        case .duplicateName:
            return 30
        case .similarShot:
            return 25
        case .largeFile:
            return 20
        case .staleFile:
            return 10
        }
    }
}

/// Filter categories for narrowing the active iOS swipe deck by smart clutter signal.
public enum iOSDeckFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case screenshots
    case largeVideos
    case similar
    case duplicates
    case archives
    case stale

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .all:
            return "All"
        case .screenshots:
            return "Screenshots"
        case .largeVideos:
            return "Large Videos"
        case .similar:
            return "Similar"
        case .duplicates:
            return "Duplicates"
        case .archives:
            return "Archives"
        case .stale:
            return "Stale"
        }
    }

    public var symbolName: String {
        switch self {
        case .all:
            return "square.stack"
        case .screenshots:
            return iOSClutterSignal.screenshot.symbolName
        case .largeVideos:
            return iOSClutterSignal.largeVideo.symbolName
        case .similar:
            return iOSClutterSignal.similarShot.symbolName
        case .duplicates:
            return iOSClutterSignal.duplicateName.symbolName
        case .archives:
            return iOSClutterSignal.archiveWithExtractedFolder.symbolName
        case .stale:
            return iOSClutterSignal.staleFile.symbolName
        }
    }

    public func matches(_ item: CleanableItem) -> Bool {
        switch self {
        case .all:
            return true
        case .screenshots:
            return item.clutterSignals.contains(.screenshot)
        case .largeVideos:
            return item.clutterSignals.contains(.largeVideo)
        case .similar:
            return item.clutterSignals.contains(.similarShot)
        case .duplicates:
            return item.clutterSignals.contains(.duplicateName)
        case .archives:
            return item.clutterSignals.contains(.archiveWithExtractedFolder)
        case .stale:
            return item.clutterSignals.contains(.staleFile)
        }
    }

    /// Indicates whether the filter primarily targets the given source kind.
    public func isRelevant(for sourceKind: CleanableSourceKind) -> Bool {
        switch self {
        case .all, .stale:
            return true
        case .screenshots, .largeVideos, .similar:
            return sourceKind == .photos
        case .duplicates, .archives:
            return sourceKind == .files
        }
    }
}

/// Immutable representation of a PhotoKit asset or Files entry in the iOS swipe deck.
public struct CleanableItem: Identifiable, Hashable, Sendable {
    public let id: String
    public let sourceKind: CleanableSourceKind
    public let title: String
    public let url: URL?
    public let fileExtension: String
    public let phAssetLocalIdentifier: String?
    public let isVideo: Bool
    public let isLivePhoto: Bool
    public let duration: TimeInterval
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let similarClusterCount: Int
    public let isDirectory: Bool
    public let folderPeekItems: [String]
    public let sizeBytes: Int64
    public let modifiedDate: Date
    public let clutterSignals: [iOSClutterSignal]
    public let priorityScore: Int
    public let pairedFolderURL: URL?
    public let pairedFolderName: String?

    public init(
        id: String,
        sourceKind: CleanableSourceKind,
        title: String,
        url: URL? = nil,
        fileExtension: String = "",
        phAssetLocalIdentifier: String? = nil,
        isVideo: Bool = false,
        isLivePhoto: Bool = false,
        duration: TimeInterval = 0,
        pixelWidth: Int = 0,
        pixelHeight: Int = 0,
        similarClusterCount: Int = 1,
        isDirectory: Bool = false,
        folderPeekItems: [String] = [],
        sizeBytes: Int64,
        modifiedDate: Date,
        clutterSignals: [iOSClutterSignal] = [],
        priorityScore: Int? = nil,
        pairedFolderURL: URL? = nil,
        pairedFolderName: String? = nil
    ) {
        self.id = id
        self.sourceKind = sourceKind
        self.title = title
        self.url = url
        self.fileExtension = fileExtension.lowercased()
        self.phAssetLocalIdentifier = phAssetLocalIdentifier
        self.isVideo = isVideo
        self.isLivePhoto = isLivePhoto
        self.duration = max(0, duration)
        self.pixelWidth = max(0, pixelWidth)
        self.pixelHeight = max(0, pixelHeight)
        self.similarClusterCount = max(1, similarClusterCount)
        self.isDirectory = isDirectory
        self.folderPeekItems = folderPeekItems
        self.sizeBytes = max(0, sizeBytes)
        self.modifiedDate = modifiedDate
        self.clutterSignals = clutterSignals
        self.priorityScore = priorityScore ?? clutterSignals.reduce(0) { $0 + $1.weight }
        self.pairedFolderURL = pairedFolderURL
        self.pairedFolderName = pairedFolderName
    }

    public var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: max(0, sizeBytes), countStyle: .file)
    }

    public var formattedAge: String {
        formattedAge(relativeTo: .now)
    }

    /// Formats the item's age relative to an explicit reference date.
    public func formattedAge(relativeTo referenceDate: Date) -> String {
        let elapsed = max(0, referenceDate.timeIntervalSince(modifiedDate))
        let days = Int(elapsed / 86_400)

        if days == 0 {
            return "Today"
        } else if days < 30 {
            return "\(days)d ago"
        } else if days < 365 {
            let months = max(1, days / 30)
            return "\(months)mo ago"
        } else {
            let years = max(1, days / 365)
            return "\(years)y ago"
        }
    }

    /// Formats video duration as `M:SS` or `H:MM:SS`, returning `nil` for non-video items with zero duration.
    public var formattedDuration: String? {
        guard isVideo || duration > 0 else { return nil }
        let totalSeconds = max(0, Int(duration.rounded()))
        let hours = totalSeconds / 3_600
        let minutes = (totalSeconds % 3_600) / 60
        let seconds = totalSeconds % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%d:%02d", minutes, seconds)
    }
}
