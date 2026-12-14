import Foundation

/// Lightweight value describing a filesystem entry for pure, testable analysis on iOS.
public struct iOSFileEntry: Hashable, Sendable {
    public let url: URL
    public let name: String
    public let fileExtension: String
    public let sizeBytes: Int64
    public let modifiedDate: Date
    public let isDirectory: Bool
    public let folderPeekItems: [String]
    public let isHidden: Bool

    public init(
        url: URL,
        name: String? = nil,
        fileExtension: String? = nil,
        sizeBytes: Int64,
        modifiedDate: Date,
        isDirectory: Bool = false,
        folderPeekItems: [String] = [],
        isHidden: Bool? = nil
    ) {
        let resolvedName = name ?? url.lastPathComponent
        self.url = url
        self.name = resolvedName
        self.fileExtension = (fileExtension ?? url.pathExtension).lowercased()
        self.sizeBytes = max(0, sizeBytes)
        self.modifiedDate = modifiedDate
        self.isDirectory = isDirectory
        self.folderPeekItems = folderPeekItems
        self.isHidden = isHidden ?? resolvedName.hasPrefix(".")
    }
}

/// Scans an iOS Files folder (including security-scoped document picker URLs) and ranks clutter candidates.
public struct FilesFolderScanner: Sendable {
    public static let largeFileThresholdBytes: Int64 = 100 * 1024 * 1024
    public static let staleFileInterval: TimeInterval = 30 * 86_400
    public static let archiveExtensions: Set<String> = ["zip", "tar", "tgz", "gz", "7z", "rar"]

    private static let maxPeekItems = 4
    private static let maxDirectoryEnumerationEntries = 10_000

    /// Reads immediate non-hidden contents of `folderURL`, balancing security-scoped resource access safely.
    public static func scanFolder(at folderURL: URL, now: Date = .now) throws -> [CleanableItem] {
        let didStartAccess = folderURL.startAccessingSecurityScopedResource()
        defer {
            if didStartAccess {
                folderURL.stopAccessingSecurityScopedResource()
            }
        }

        let resourceKeys: Set<URLResourceKey> = [
            .isDirectoryKey,
            .isSymbolicLinkKey,
            .isHiddenKey,
            .fileSizeKey,
            .totalFileSizeKey,
            .contentModificationDateKey
        ]

        let childURLs = try FileManager.default.contentsOfDirectory(
            at: folderURL,
            includingPropertiesForKeys: Array(resourceKeys),
            options: [.skipsHiddenFiles]
        )

        var entries: [iOSFileEntry] = []
        entries.reserveCapacity(childURLs.count)

        for childURL in childURLs {
            let name = childURL.lastPathComponent
            if name.hasPrefix(".") {
                continue
            }

            let values = try? childURL.resourceValues(forKeys: resourceKeys)
            if values?.isHidden == true {
                continue
            }

            let isSymlink = values?.isSymbolicLink ?? false
            let isDirectory = !isSymlink && (values?.isDirectory ?? false)
            let modifiedDate = values?.contentModificationDate ?? now

            let sizeBytes: Int64
            let peekItems: [String]

            if isDirectory {
                let summary = summarizeDirectory(at: childURL)
                sizeBytes = summary.sizeBytes
                peekItems = summary.peekItems
            } else {
                let rawSize = values?.fileSize ?? values?.totalFileSize ?? 0
                sizeBytes = Int64(max(0, rawSize))
                peekItems = []
            }

            entries.append(
                iOSFileEntry(
                    url: childURL,
                    name: name,
                    fileExtension: childURL.pathExtension.lowercased(),
                    sizeBytes: sizeBytes,
                    modifiedDate: modifiedDate,
                    isDirectory: isDirectory,
                    folderPeekItems: peekItems,
                    isHidden: false
                )
            )
        }

        return analyzeFileEntries(entries, now: now)
    }

    /// Pure deterministic analyzer that detects duplicate copies, extracted archives, large files, and stale files.
    public static func analyzeFileEntries(_ entries: [iOSFileEntry], now: Date = .now) -> [CleanableItem] {
        let visibleEntries = entries.filter { !$0.isHidden && !$0.name.hasPrefix(".") }

        var siblingDirectoriesByLowercasedName: [String: [iOSFileEntry]] = [:]
        for entry in visibleEntries where entry.isDirectory {
            siblingDirectoriesByLowercasedName[entry.name.lowercased(), default: []].append(entry)
        }

        let staleCutoff = now.addingTimeInterval(-staleFileInterval)

        let items = visibleEntries.map { entry -> CleanableItem in
            var signals: [iOSClutterSignal] = []
            let ext = entry.fileExtension.lowercased()
            var pairedFolderURL: URL?
            var pairedFolderName: String?

            if !entry.isDirectory,
               archiveExtensions.contains(ext),
               let archiveStem = archiveExtractedFolderStem(for: entry.name, fileExtension: ext),
               let candidates = siblingDirectoriesByLowercasedName[archiveStem.lowercased()],
               let matchedFolder = candidates.first(where: { $0.name == archiveStem }) ?? candidates.first {
                signals.append(.archiveWithExtractedFolder)
                pairedFolderURL = matchedFolder.url
                pairedFolderName = matchedFolder.name
            }

            let stem = duplicateCheckStem(for: entry)
            if isDuplicateNameStem(stem) {
                signals.append(.duplicateName)
            }

            if entry.sizeBytes >= largeFileThresholdBytes {
                signals.append(.largeFile)
            }

            if entry.modifiedDate < staleCutoff {
                signals.append(.staleFile)
            }

            let score = signals.reduce(0) { $0 + $1.weight }
            let standardizedURL = entry.url.standardizedFileURL

            return CleanableItem(
                id: standardizedURL.path,
                sourceKind: .files,
                title: entry.name,
                url: standardizedURL,
                fileExtension: ext,
                phAssetLocalIdentifier: nil,
                isVideo: false,
                isLivePhoto: false,
                duration: 0,
                pixelWidth: 0,
                pixelHeight: 0,
                similarClusterCount: 1,
                isDirectory: entry.isDirectory,
                folderPeekItems: Array(entry.folderPeekItems.prefix(maxPeekItems)),
                sizeBytes: entry.sizeBytes,
                modifiedDate: entry.modifiedDate,
                clutterSignals: signals,
                priorityScore: score,
                pairedFolderURL: pairedFolderURL?.standardizedFileURL,
                pairedFolderName: pairedFolderName
            )
        }

        return items.sorted { lhs, rhs in
            if lhs.priorityScore != rhs.priorityScore {
                return lhs.priorityScore > rhs.priorityScore
            }
            if lhs.sizeBytes != rhs.sizeBytes {
                return lhs.sizeBytes > rhs.sizeBytes
            }
            let titleOrder = lhs.title.localizedCaseInsensitiveCompare(rhs.title)
            if titleOrder != .orderedSame {
                return titleOrder == .orderedAscending
            }
            return lhs.title < rhs.title
        }
    }

    // MARK: - Helpers

    private static func duplicateCheckStem(for entry: iOSFileEntry) -> String {
        if entry.isDirectory {
            return entry.name
        }
        let lowercased = entry.name.lowercased()
        if lowercased.hasSuffix(".tar.gz"), entry.name.count > 7 {
            return String(entry.name.dropLast(7))
        }
        if !entry.fileExtension.isEmpty {
            let suffix = "." + entry.fileExtension.lowercased()
            if lowercased.hasSuffix(suffix), entry.name.count > suffix.count {
                return String(entry.name.dropLast(suffix.count))
            }
        }
        return (entry.name as NSString).deletingPathExtension
    }

    private static func archiveExtractedFolderStem(for name: String, fileExtension: String) -> String? {
        let lowercased = name.lowercased()
        if lowercased.hasSuffix(".tar.gz"), name.count > 7 {
            return String(name.dropLast(7))
        }
        let suffix = "." + fileExtension.lowercased()
        if lowercased.hasSuffix(suffix), name.count > suffix.count {
            return String(name.dropLast(suffix.count))
        }
        let stripped = (name as NSString).deletingPathExtension
        return stripped.isEmpty ? nil : stripped
    }

    private static func isDuplicateNameStem(_ stem: String) -> Bool {
        if stem.range(of: #" \(\d+\)$"#, options: .regularExpression) != nil {
            return true
        }
        if stem.range(of: #" copy(\s*\d*)?$"#, options: [.regularExpression, .caseInsensitive]) != nil {
            return true
        }
        return false
    }

    private static func summarizeDirectory(at directoryURL: URL) -> (sizeBytes: Int64, peekItems: [String]) {
        let fileManager = FileManager.default
        let immediateURLs = (try? fileManager.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: [.isHiddenKey],
            options: [.skipsHiddenFiles]
        )) ?? []

        let peekItems = immediateURLs
            .map(\.lastPathComponent)
            .filter { !$0.hasPrefix(".") }
            .sorted { lhs, rhs in
                let order = lhs.localizedStandardCompare(rhs)
                if order != .orderedSame {
                    return order == .orderedAscending
                }
                return lhs < rhs
            }
            .prefix(maxPeekItems)

        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        guard let enumerator = fileManager.enumerator(
            at: directoryURL,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles],
            errorHandler: { _, _ in true }
        ) else {
            return (0, Array(peekItems))
        }

        var totalBytes: Int64 = 0
        var visitedCount = 0

        for case let fileURL as URL in enumerator {
            visitedCount += 1
            if visitedCount > maxDirectoryEnumerationEntries {
                break
            }

            if fileURL.lastPathComponent.hasPrefix(".") {
                continue
            }

            guard let values = try? fileURL.resourceValues(forKeys: Set(keys)) else {
                continue
            }
            if values.isSymbolicLink == true {
                continue
            }
            if values.isRegularFile == true, let fileSize = values.fileSize {
                totalBytes += Int64(max(0, fileSize))
            }
        }

        return (totalBytes, Array(peekItems))
    }
}
