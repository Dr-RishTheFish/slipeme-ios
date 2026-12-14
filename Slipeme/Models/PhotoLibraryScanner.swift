import Foundation
import Photos

/// Lightweight value describing a PhotoKit asset for pure, deterministic testing without library permissions.
public struct PhotoAssetEntry: Hashable, Sendable {
    public let localIdentifier: String
    public let title: String?
    public let filename: String?
    public let fileExtension: String
    public let mediaType: PHAssetMediaType
    public let mediaSubtypes: PHAssetMediaSubtype
    public let creationDate: Date
    public let modificationDate: Date?
    public let duration: TimeInterval
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let sizeBytes: Int64

    public init(
        localIdentifier: String,
        title: String? = nil,
        filename: String? = nil,
        fileExtension: String? = nil,
        mediaType: PHAssetMediaType = .image,
        mediaSubtypes: PHAssetMediaSubtype = [],
        creationDate: Date,
        modificationDate: Date? = nil,
        duration: TimeInterval = 0,
        pixelWidth: Int = 0,
        pixelHeight: Int = 0,
        sizeBytes: Int64 = 0
    ) {
        self.localIdentifier = localIdentifier
        self.title = title
        self.filename = filename
        let resolvedExt = fileExtension ?? ((filename as NSString?)?.pathExtension ?? "")
        self.fileExtension = resolvedExt.lowercased()
        self.mediaType = mediaType
        self.mediaSubtypes = mediaSubtypes
        self.creationDate = creationDate
        self.modificationDate = modificationDate
        self.duration = max(0, duration)
        self.pixelWidth = max(0, pixelWidth)
        self.pixelHeight = max(0, pixelHeight)
        self.sizeBytes = max(0, sizeBytes)
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(localIdentifier)
        hasher.combine(title)
        hasher.combine(filename)
        hasher.combine(fileExtension)
        hasher.combine(mediaType.rawValue)
        hasher.combine(mediaSubtypes.rawValue)
        hasher.combine(creationDate)
        hasher.combine(modificationDate)
        hasher.combine(duration)
        hasher.combine(pixelWidth)
        hasher.combine(pixelHeight)
        hasher.combine(sizeBytes)
    }
}

/// Scans the iOS Photo Library and prioritizes screenshots, large videos, rapid-fire bursts, and stale media.
public struct PhotoLibraryScanner: Sendable {
    public static let largeVideoThresholdBytes: Int64 = 50 * 1024 * 1024
    public static let largeVideoMinDuration: TimeInterval = 60
    public static let similarShotMaxDelta: TimeInterval = 3.0
    public static let staleFileInterval: TimeInterval = 30 * 86_400

    /// Returns the current authorization status, requesting read-write access if not yet determined.
    public static func requestAuthorizationIfNeeded() async -> PHAuthorizationStatus {
        let current = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if current == .notDetermined {
            return await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        }
        return current
    }

    /// Scans the user's Photo Library when authorized and returns clutter-prioritized `CleanableItem` values.
    public static func scanLibrary(now: Date = .now) async -> [CleanableItem] {
        let status = await requestAuthorizationIfNeeded()
        guard status == .authorized || status == .limited else {
            return []
        }

        return await Task.detached(priority: .userInitiated) {
            guard !Task.isCancelled else { return [] }
            let entries = fetchAssetEntries(now: now)
            guard !Task.isCancelled else { return [] }
            return analyzePhotoEntries(entries, now: now)
        }.value
    }

    /// Pure deterministic analyzer that clusters rapid-fire shots, assigns clutter signals, and ranks items.
    public static func analyzePhotoEntries(_ entries: [PhotoAssetEntry], now: Date = .now) -> [CleanableItem] {
        guard !entries.isEmpty else { return [] }

        let clusterCountsByID = computeRapidFireClusterCounts(for: entries)
        let staleCutoff = now.addingTimeInterval(-staleFileInterval)

        let items = entries.map { entry -> CleanableItem in
            var signals: [iOSClutterSignal] = []

            let isScreenshot = entry.mediaSubtypes.contains(.photoScreenshot)
            let isVideo = entry.mediaType == .video
            let isLivePhoto = entry.mediaSubtypes.contains(.photoLive)
            let clusterCount = clusterCountsByID[entry.localIdentifier] ?? 1
            let effectiveDate = entry.modificationDate ?? entry.creationDate

            if isScreenshot {
                signals.append(.screenshot)
            }

            if isVideo && (entry.sizeBytes >= largeVideoThresholdBytes || entry.duration >= largeVideoMinDuration) {
                signals.append(.largeVideo)
            }

            if clusterCount > 1 {
                signals.append(.similarShot)
            }

            if effectiveDate < staleCutoff {
                signals.append(.staleFile)
            }

            let resolvedTitle = resolvedTitle(for: entry, isScreenshot: isScreenshot, isVideo: isVideo, isLivePhoto: isLivePhoto)
            let resolvedExtension = resolvedExtension(for: entry, isScreenshot: isScreenshot, isVideo: isVideo)
            let score = signals.reduce(0) { $0 + $1.weight }

            return CleanableItem(
                id: entry.localIdentifier,
                sourceKind: .photos,
                title: resolvedTitle,
                url: nil,
                fileExtension: resolvedExtension,
                phAssetLocalIdentifier: entry.localIdentifier,
                isVideo: isVideo,
                isLivePhoto: isLivePhoto,
                duration: entry.duration,
                pixelWidth: entry.pixelWidth,
                pixelHeight: entry.pixelHeight,
                similarClusterCount: clusterCount,
                isDirectory: false,
                folderPeekItems: [],
                sizeBytes: entry.sizeBytes,
                modifiedDate: effectiveDate,
                clutterSignals: signals,
                priorityScore: score,
                pairedFolderURL: nil,
                pairedFolderName: nil
            )
        }

        return items.sorted { lhs, rhs in
            if lhs.priorityScore != rhs.priorityScore {
                return lhs.priorityScore > rhs.priorityScore
            }
            if lhs.sizeBytes != rhs.sizeBytes {
                return lhs.sizeBytes > rhs.sizeBytes
            }
            if lhs.modifiedDate != rhs.modifiedDate {
                return lhs.modifiedDate < rhs.modifiedDate
            }
            let titleOrder = lhs.title.localizedCaseInsensitiveCompare(rhs.title)
            if titleOrder != .orderedSame {
                return titleOrder == .orderedAscending
            }
            return lhs.id < rhs.id
        }
    }

    // MARK: - Helpers

    private static func computeRapidFireClusterCounts(for entries: [PhotoAssetEntry]) -> [String: Int] {
        // Cluster non-video image shots taken within `similarShotMaxDelta` (3.0s) of adjacent shots.
        let imageShots = entries
            .filter { $0.mediaType == .image }
            .sorted { lhs, rhs in
                if lhs.creationDate != rhs.creationDate {
                    return lhs.creationDate < rhs.creationDate
                }
                return lhs.localIdentifier < rhs.localIdentifier
            }

        var counts: [String: Int] = [:]
        guard !imageShots.isEmpty else { return counts }

        var currentCluster: [PhotoAssetEntry] = [imageShots[0]]

        for entry in imageShots.dropFirst() {
            if let previous = currentCluster.last,
               abs(entry.creationDate.timeIntervalSince(previous.creationDate)) <= similarShotMaxDelta {
                currentCluster.append(entry)
            } else {
                let clusterSize = currentCluster.count
                for member in currentCluster {
                    counts[member.localIdentifier] = clusterSize
                }
                currentCluster = [entry]
            }
        }

        let finalSize = currentCluster.count
        for member in currentCluster {
            counts[member.localIdentifier] = finalSize
        }

        return counts
    }

    private static func fetchAssetEntries(now: Date) -> [PhotoAssetEntry] {
        let options = PHFetchOptions()
        options.includeHiddenAssets = false
        options.includeAssetSourceTypes = [.typeUserLibrary]
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]

        let fetchResult = PHAsset.fetchAssets(with: options)
        var entries: [PhotoAssetEntry] = []
        entries.reserveCapacity(fetchResult.count)

        let fileSizeSelector = NSSelectorFromString("fileSize")
        let dataSizeSelector = NSSelectorFromString("dataSize")

        fetchResult.enumerateObjects { asset, _, stop in
            if Task.isCancelled {
                stop.pointee = true
                return
            }

            let metadata = assetResourceMetadata(
                for: asset,
                fileSizeSelector: fileSizeSelector,
                dataSizeSelector: dataSizeSelector
            )
            let creationDate = asset.creationDate ?? asset.modificationDate ?? now

            entries.append(
                PhotoAssetEntry(
                    localIdentifier: asset.localIdentifier,
                    title: nil,
                    filename: metadata.filename,
                    fileExtension: (metadata.filename as NSString?)?.pathExtension,
                    mediaType: asset.mediaType,
                    mediaSubtypes: asset.mediaSubtypes,
                    creationDate: creationDate,
                    modificationDate: asset.modificationDate,
                    duration: asset.duration,
                    pixelWidth: asset.pixelWidth,
                    pixelHeight: asset.pixelHeight,
                    sizeBytes: metadata.sizeBytes
                )
            )
        }

        return entries
    }

    private static func assetResourceMetadata(
        for asset: PHAsset,
        fileSizeSelector: Selector,
        dataSizeSelector: Selector
    ) -> (filename: String?, sizeBytes: Int64) {
        let resources = PHAssetResource.assetResources(for: asset)
        guard !resources.isEmpty else { return (nil, 0) }

        let preferredOrder: [PHAssetResourceType] = [
            .fullSizeVideo,
            .video,
            .fullSizePhoto,
            .photo,
            .audio
        ]

        let primaryResource = preferredOrder
            .lazy
            .compactMap { type in resources.first(where: { $0.type == type }) }
            .first ?? resources.first

        let filename = primaryResource?.originalFilename

        var totalBytes: Int64 = 0
        if let primaryResource {
            totalBytes += resourceByteSize(
                primaryResource,
                fileSizeSelector: fileSizeSelector,
                dataSizeSelector: dataSizeSelector
            )
        }

        // Include paired Live Photo video component if present alongside the still photo.
        if asset.mediaSubtypes.contains(.photoLive),
           let pairedVideo = resources.first(where: { $0.type == .fullSizePairedVideo })
            ?? resources.first(where: { $0.type == .pairedVideo }) {
            totalBytes += resourceByteSize(
                pairedVideo,
                fileSizeSelector: fileSizeSelector,
                dataSizeSelector: dataSizeSelector
            )
        }

        return (filename, totalBytes)
    }

    private static func resourceByteSize(
        _ resource: PHAssetResource,
        fileSizeSelector: Selector,
        dataSizeSelector: Selector
    ) -> Int64 {
        if resource.responds(to: dataSizeSelector),
           let dataSize = resource.value(forKey: "dataSize") as? NSNumber {
            return max(0, dataSize.int64Value)
        }
        if resource.responds(to: fileSizeSelector),
           let sizeNumber = resource.value(forKey: "fileSize") as? NSNumber {
            return max(0, sizeNumber.int64Value)
        }
        return 0
    }

    private static func resolvedTitle(
        for entry: PhotoAssetEntry,
        isScreenshot: Bool,
        isVideo: Bool,
        isLivePhoto: Bool
    ) -> String {
        if let explicitTitle = entry.title?.trimmingCharacters(in: .whitespacesAndNewlines),
           !explicitTitle.isEmpty {
            return explicitTitle
        }
        if let filename = entry.filename?.trimmingCharacters(in: .whitespacesAndNewlines),
           !filename.isEmpty {
            return filename
        }
        if isScreenshot {
            return "Screenshot"
        }
        if isVideo {
            return "Video"
        }
        if isLivePhoto {
            return "Live Photo"
        }
        return "Photo"
    }

    private static func resolvedExtension(
        for entry: PhotoAssetEntry,
        isScreenshot: Bool,
        isVideo: Bool
    ) -> String {
        if !entry.fileExtension.isEmpty {
            return entry.fileExtension.lowercased()
        }
        if isVideo {
            return "mov"
        }
        if isScreenshot {
            return "png"
        }
        return "heic"
    }
}
