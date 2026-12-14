import Foundation

/// Thread-safe `UserDefaults` persistence for kept item signatures, recent move folders, and recent Photo album IDs.
public final class iOSSessionStore: @unchecked Sendable {
    private let userDefaults: UserDefaults
    private let lock = NSLock()
    private let photosKeptKey = "com.slipeme.ios.keptSignatures.photos"
    private let filesKeptKeyPrefix = "com.slipeme.ios.keptSignatures.files."
    private let recentMoveFoldersKey = "com.slipeme.ios.recentMoveFolders"
    private let recentPhotoAlbumIDsKey = "com.slipeme.ios.recentPhotoAlbumIDs"
    private let maxRecentMoveFolders = 3
    private let maxRecentPhotoAlbums = 5
    private let timestampTolerance: TimeInterval = 1e-6

    public init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
    }

    // MARK: - Kept Signatures (id + modifiedDate)

    /// Returns true if the item has a saved kept signature matching its current modification timestamp.
    public func isKept(_ item: CleanableItem, inFolder folderURL: URL? = nil) -> Bool {
        lock.withLock {
            let key = storageKey(for: item.sourceKind, folderURL: folderURL ?? fallbackFolderURL(for: item))
            let signatures = loadSignaturesLocked(forKey: key)
            guard let savedTimestamp = signatures[item.id] else {
                return false
            }
            return abs(savedTimestamp - item.modifiedDate.timeIntervalSince1970) < timestampTolerance
        }
    }

    /// Records the item's identifier and modification timestamp as kept.
    public func markKept(_ item: CleanableItem, inFolder folderURL: URL? = nil) {
        lock.withLock {
            let key = storageKey(for: item.sourceKind, folderURL: folderURL ?? fallbackFolderURL(for: item))
            var signatures = loadSignaturesLocked(forKey: key)
            signatures[item.id] = item.modifiedDate.timeIntervalSince1970
            saveSignaturesLocked(signatures, forKey: key)
        }
    }

    /// Removes a kept item's signature (used when undoing a Keep or Quick Sort action).
    public func unmarkKept(_ item: CleanableItem, inFolder folderURL: URL? = nil) {
        lock.withLock {
            let key = storageKey(for: item.sourceKind, folderURL: folderURL ?? fallbackFolderURL(for: item))
            var signatures = loadSignaturesLocked(forKey: key)
            signatures.removeValue(forKey: item.id)
            saveSignaturesLocked(signatures, forKey: key)
        }
    }

    /// Clears all remembered kept signatures for the Photos source.
    public func resetPhotos() {
        lock.withLock {
            userDefaults.removeObject(forKey: photosKeptKey)
        }
    }

    /// Clears all remembered kept signatures for the given Files folder.
    public func resetFolder(_ folderURL: URL) {
        lock.withLock {
            userDefaults.removeObject(forKey: storageKey(for: .files, folderURL: folderURL))
        }
    }

    /// Clears remembered kept signatures for the specified source kind and optional folder.
    public func reset(sourceKind: CleanableSourceKind, folderURL: URL? = nil) {
        lock.withLock {
            let key = storageKey(for: sourceKind, folderURL: folderURL)
            userDefaults.removeObject(forKey: key)
        }
    }

    /// Returns the number of remembered kept signatures for the given source kind and optional folder.
    public func keptCount(for sourceKind: CleanableSourceKind, folderURL: URL? = nil) -> Int {
        lock.withLock {
            if sourceKind == .files && folderURL == nil {
                return 0
            }
            let key = storageKey(for: sourceKind, folderURL: folderURL)
            return loadSignaturesLocked(forKey: key).count
        }
    }

    // MARK: - Recent Custom Move Folders (max 3)

    /// Returns up to 3 recently used custom destination folders in most-recently-used order.
    public func recentMoveFolders() -> [URL] {
        lock.withLock {
            let paths = userDefaults.stringArray(forKey: recentMoveFoldersKey) ?? []
            var seen: Set<String> = []
            var urls: [URL] = []
            for path in paths {
                let standardized = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
                if seen.insert(standardized.path).inserted {
                    urls.append(standardized)
                }
                if urls.count >= maxRecentMoveFolders {
                    break
                }
            }
            return urls
        }
    }

    /// Records a custom destination folder at the front of recent moves, capped at 3 unique standardized paths.
    public func recordMoveFolder(_ url: URL) {
        lock.withLock {
            let standardizedPath = url.standardizedFileURL.path
            var paths = (userDefaults.stringArray(forKey: recentMoveFoldersKey) ?? [])
                .map { URL(fileURLWithPath: $0, isDirectory: true).standardizedFileURL.path }
            paths.removeAll { $0 == standardizedPath }
            paths.insert(standardizedPath, at: 0)
            if paths.count > maxRecentMoveFolders {
                paths = Array(paths.prefix(maxRecentMoveFolders))
            }
            userDefaults.set(paths, forKey: recentMoveFoldersKey)
        }
    }

    // MARK: - Recent Photo Album IDs

    /// Returns recently used Photo album local identifiers in most-recently-used order.
    public func recentPhotoAlbumIDs() -> [String] {
        lock.withLock {
            let rawIDs = userDefaults.stringArray(forKey: recentPhotoAlbumIDsKey) ?? []
            var seen: Set<String> = []
            var unique: [String] = []
            for albumID in rawIDs where !albumID.isEmpty {
                if seen.insert(albumID).inserted {
                    unique.append(albumID)
                }
                if unique.count >= maxRecentPhotoAlbums {
                    break
                }
            }
            return unique
        }
    }

    /// Records a Photo album local identifier at the front of recent album selections.
    public func recordPhotoAlbumID(_ localIdentifier: String) {
        guard !localIdentifier.isEmpty else { return }
        lock.withLock {
            var ids = userDefaults.stringArray(forKey: recentPhotoAlbumIDsKey) ?? []
            ids.removeAll { $0 == localIdentifier }
            ids.insert(localIdentifier, at: 0)
            if ids.count > maxRecentPhotoAlbums {
                ids = Array(ids.prefix(maxRecentPhotoAlbums))
            }
            userDefaults.set(ids, forKey: recentPhotoAlbumIDsKey)
        }
    }

    // MARK: - Helpers

    private func fallbackFolderURL(for item: CleanableItem) -> URL? {
        guard item.sourceKind == .files else { return nil }
        return item.url?.deletingLastPathComponent()
    }

    private func storageKey(for sourceKind: CleanableSourceKind, folderURL: URL?) -> String {
        switch sourceKind {
        case .photos:
            return photosKeptKey
        case .files:
            let path = (folderURL ?? URL(fileURLWithPath: "/", isDirectory: true)).standardizedFileURL.path
            return filesKeptKeyPrefix + path
        }
    }

    private func loadSignaturesLocked(forKey key: String) -> [String: TimeInterval] {
        userDefaults.dictionary(forKey: key) as? [String: TimeInterval] ?? [:]
    }

    private func saveSignaturesLocked(_ signatures: [String: TimeInterval], forKey key: String) {
        if signatures.isEmpty {
            userDefaults.removeObject(forKey: key)
        } else {
            userDefaults.set(signatures, forKey: key)
        }
    }
}
