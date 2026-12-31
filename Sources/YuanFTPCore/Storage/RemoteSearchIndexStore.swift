import Foundation
import CryptoKit

public struct IndexedRemoteEntry: Identifiable, Codable, Hashable, Sendable {
    public let name: String
    public let rawNameBytes: Data
    public let path: String
    public let parentPath: String
    public let isDirectory: Bool
    public let size: Int64
    public let modifiedAt: Date?
    public let permissions: String?
    public let pinyinFull: String
    public let pinyinInitials: String
    public let pathPinyinFull: String
    public let pathPinyinInitials: String

    public var id: String {
        RemoteItem.makeDisambiguatedID(path: path, name: name, rawNameBytes: rawNameBytes)
    }

    public init(from item: RemoteItem) {
        self.init(from: item, parentPinyinFull: "", parentPinyinInitials: "")
    }

    public init(from item: RemoteItem, parentPinyinFull: String, parentPinyinInitials: String) {
        let normalizedPath = ListingParser.normalizeRemotePath(item.path)
        self.name = item.name
        self.rawNameBytes = item.rawNameBytes
        self.path = normalizedPath
        self.parentPath = ListingParser.parentRemotePath(of: normalizedPath)
        self.isDirectory = item.isDirectory
        self.size = item.size
        self.modifiedAt = item.modifiedAt
        self.permissions = item.permissions
        // Lazy Pinyin: computed on demand during ASCII searches instead of blocking bulk crawls on @MainActor.
        self.pinyinFull = ""
        self.pinyinInitials = ""
        self.pathPinyinFull = ""
        self.pathPinyinInitials = ""
    }

    private enum CodingKeys: String, CodingKey {
        case name, rawNameBytes, path, parentPath, isDirectory, size, modifiedAt, permissions
        case pinyinFull, pinyinInitials, pathPinyinFull, pathPinyinInitials
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.name = try c.decode(String.self, forKey: .name)
        self.rawNameBytes = try c.decode(Data.self, forKey: .rawNameBytes)
        self.path = try c.decode(String.self, forKey: .path)
        self.parentPath = try c.decode(String.self, forKey: .parentPath)
        self.isDirectory = try c.decode(Bool.self, forKey: .isDirectory)
        self.size = try c.decode(Int64.self, forKey: .size)
        self.modifiedAt = try c.decodeIfPresent(Date.self, forKey: .modifiedAt)
        self.permissions = try c.decodeIfPresent(String.self, forKey: .permissions)
        self.pinyinFull = try c.decodeIfPresent(String.self, forKey: .pinyinFull) ?? ""
        self.pinyinInitials = try c.decodeIfPresent(String.self, forKey: .pinyinInitials) ?? ""
        self.pathPinyinFull = try c.decodeIfPresent(String.self, forKey: .pathPinyinFull) ?? ""
        self.pathPinyinInitials = try c.decodeIfPresent(String.self, forKey: .pathPinyinInitials) ?? ""
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(name, forKey: .name)
        try c.encode(rawNameBytes, forKey: .rawNameBytes)
        try c.encode(path, forKey: .path)
        try c.encode(parentPath, forKey: .parentPath)
        try c.encode(isDirectory, forKey: .isDirectory)
        try c.encode(size, forKey: .size)
        try c.encodeIfPresent(modifiedAt, forKey: .modifiedAt)
        try c.encodeIfPresent(permissions, forKey: .permissions)
        if !pinyinFull.isEmpty { try c.encode(pinyinFull, forKey: .pinyinFull) }
        if !pinyinInitials.isEmpty { try c.encode(pinyinInitials, forKey: .pinyinInitials) }
        if !pathPinyinFull.isEmpty { try c.encode(pathPinyinFull, forKey: .pathPinyinFull) }
        if !pathPinyinInitials.isEmpty { try c.encode(pathPinyinInitials, forKey: .pathPinyinInitials) }
    }

    public func toRemoteItem(calculatedSize: Int64? = nil) -> RemoteItem {
        RemoteItem(
            name: name,
            rawNameBytes: rawNameBytes,
            path: path,
            isDirectory: isDirectory,
            size: size,
            calculatedSize: isDirectory ? calculatedSize : nil,
            modifiedAt: modifiedAt,
            permissions: permissions
        )
    }
}

public struct RemoteIndexQueueItem: Codable, Hashable, Sendable {
    public let path: String
    public let depth: Int

    public init(path: String, depth: Int) {
        self.path = path
        self.depth = depth
    }
}

public struct RemoteIndexCheckpoint: Codable, Sendable {
    public var schemaVersion: Int?
    public var priorityRoot: String
    public var phase: Int
    public var phase1Queue: [RemoteIndexQueueItem]
    public var phase2Queue: [RemoteIndexQueueItem]
    public var visitedDirs: [String]
    public var phase2SeenDirs: [String]
    public var phase1Done: Int
    public var phase2Done: Int
    public var isCompleted: Bool

    public init(
        schemaVersion: Int? = RemoteSearchIndexStore.currentCheckpointVersion,
        priorityRoot: String,
        phase: Int,
        phase1Queue: [RemoteIndexQueueItem],
        phase2Queue: [RemoteIndexQueueItem],
        visitedDirs: [String],
        phase2SeenDirs: [String],
        phase1Done: Int,
        phase2Done: Int,
        isCompleted: Bool
    ) {
        self.schemaVersion = schemaVersion
        self.priorityRoot = priorityRoot
        self.phase = phase
        self.phase1Queue = phase1Queue
        self.phase2Queue = phase2Queue
        self.visitedDirs = visitedDirs
        self.phase2SeenDirs = phase2SeenDirs
        self.phase1Done = phase1Done
        self.phase2Done = phase2Done
        self.isCompleted = isCompleted
    }
}

public struct RemoteIndexStats: Sendable {
    public let directoryCount: Int
    public let itemCount: Int
    public let updatedAt: Date?
    public let isCompleted: Bool
    public let hasResumableCheckpoint: Bool
    public let pendingDirectoryCount: Int

    public init(
        directoryCount: Int,
        itemCount: Int,
        updatedAt: Date?,
        isCompleted: Bool = false,
        hasResumableCheckpoint: Bool = false,
        pendingDirectoryCount: Int = 0
    ) {
        self.directoryCount = directoryCount
        self.itemCount = itemCount
        self.updatedAt = updatedAt
        self.isCompleted = isCompleted
        self.hasResumableCheckpoint = hasResumableCheckpoint
        self.pendingDirectoryCount = pendingDirectoryCount
    }
}

private struct RemoteIndexSnapshot: Codable, Sendable {
    var serverKey: String
    var updatedAt: Date
    var entriesByDir: [String: [IndexedRemoteEntry]]
    var folderSizes: [String: Int64]?
    var checkpoint: RemoteIndexCheckpoint?
    var cachedItemCount: Int?
}

/// Persists per-server remote directory trees and aggregated recursive folder sizes
/// for instant offline global fuzzy & Pinyin search and immediate folder size display.
public final class RemoteSearchIndexStore: @unchecked Sendable {
    public static let currentCheckpointVersion = 3

    private let baseDirectory: URL
    private let lock = NSLock()
    private let ioQueue = DispatchQueue(label: "com.yuanftp.remoteindex.io", qos: .utility)
    private var cache: [String: RemoteIndexSnapshot] = [:]
    private var pendingAsyncSaves: [String: DispatchWorkItem] = [:]

    public init(directoryURL: URL? = nil) {
        if let directoryURL {
            self.baseDirectory = directoryURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            self.baseDirectory = appSupport
                .appendingPathComponent("YuanFTP", isDirectory: true)
                .appendingPathComponent("search_index", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: baseDirectory, withIntermediateDirectories: true)
    }

    @discardableResult
    public func updateDirectory(serverKey: String, dirPath: String, items: [RemoteItem], persist: Bool = true) -> Bool {
        let normalizedDir = ListingParser.normalizeRemotePath(dirPath)
        let indexed = items.map {
            IndexedRemoteEntry(from: $0, parentPinyinFull: "", parentPinyinInitials: "")
        }
        let newChildDirs = Set(indexed.filter(\.isDirectory).map(\.path))

        lock.lock()
        var snapshot = loadLocked(serverKey: serverKey)
            ?? RemoteIndexSnapshot(serverKey: serverKey, updatedAt: Date(), entriesByDir: [:], cachedItemCount: 0)

        var itemCount = snapshot.cachedItemCount ?? snapshot.entriesByDir.values.reduce(0) { $0 + $1.count }
        let didChange: Bool
        if let oldEntries = snapshot.entriesByDir[normalizedDir] {
            if oldEntries.count != indexed.count {
                didChange = true
            } else {
                didChange = zip(oldEntries, indexed).contains { lhs, rhs in
                    lhs.path != rhs.path ||
                    lhs.rawNameBytes != rhs.rawNameBytes ||
                    lhs.isDirectory != rhs.isDirectory ||
                    lhs.size != rhs.size ||
                    lhs.modifiedAt != rhs.modifiedAt
                }
            }
            itemCount -= oldEntries.count
            // Prune orphan subtrees for any child directories removed from `normalizedDir`.
            for oldEntry in oldEntries where oldEntry.isDirectory && !newChildDirs.contains(oldEntry.path) {
                itemCount -= removeSubtreeLocked(in: &snapshot, pathPrefix: oldEntry.path)
            }
        } else {
            didChange = true
        }

        snapshot.entriesByDir[normalizedDir] = indexed
        itemCount += indexed.count
        snapshot.cachedItemCount = max(0, itemCount)
        snapshot.updatedAt = Date()
        if persist {
            snapshot.folderSizes = Self.computeFolderSizes(entriesByDir: snapshot.entriesByDir)
            cache[serverKey] = snapshot
            let toSave = snapshot
            lock.unlock()
            ioQueue.sync {
                self.saveToDisk(toSave)
            }
        } else {
            if didChange {
                // Lazy dirty marker: avoid O(N^2) recursive folder size recomputation during bulk crawls.
                snapshot.folderSizes = nil
            }
            cache[serverKey] = snapshot
            lock.unlock()
        }
        return didChange
    }

    public func cachedItems(serverKey: String, dirPath: String) -> [RemoteItem]? {
        let norm = ListingParser.normalizeRemotePath(dirPath)
        lock.lock()
        defer { lock.unlock() }
        guard let entries = loadLocked(serverKey: serverKey)?.entriesByDir[norm] else { return nil }
        return entries.map { $0.toRemoteItem() }
    }

    public func upsertItem(serverKey: String, item: RemoteItem, persist: Bool = false) {
        let normPath = ListingParser.normalizeRemotePath(item.path)
        let parentDir = ListingParser.parentRemotePath(of: normPath)
        let parentPinyin = FuzzyMatcher.pinyinKeys(for: parentDir)
        let newEntry = IndexedRemoteEntry(from: item, parentPinyinFull: parentPinyin.full, parentPinyinInitials: parentPinyin.initials)

        lock.lock()
        var snapshot = loadLocked(serverKey: serverKey)
            ?? RemoteIndexSnapshot(serverKey: serverKey, updatedAt: Date(), entriesByDir: [:], cachedItemCount: 0)
        var itemCount = snapshot.cachedItemCount ?? snapshot.entriesByDir.values.reduce(0) { $0 + $1.count }
        var list = snapshot.entriesByDir[parentDir] ?? []
        let samePathCount = list.filter { $0.path == normPath }.count
        let matchIndex: Int?
        if let exactIdx = list.firstIndex(where: { $0.id == newEntry.id }) {
            matchIndex = exactIdx
        } else if samePathCount <= 1 {
            let newUTF8 = Data(item.name.utf8)
            matchIndex = list.firstIndex(where: {
                $0.path == normPath && ($0.rawNameBytes == newEntry.rawNameBytes || newEntry.rawNameBytes == newUTF8)
            })
        } else {
            matchIndex = nil
        }
        if let idx = matchIndex {
            list[idx] = newEntry
        } else {
            list.append(newEntry)
            itemCount += 1
        }
        snapshot.entriesByDir[parentDir] = list
        if item.isDirectory && snapshot.entriesByDir[normPath] == nil {
            snapshot.entriesByDir[normPath] = []
        }
        snapshot.cachedItemCount = max(0, itemCount)
        snapshot.folderSizes = nil
        snapshot.updatedAt = Date()
        cache[serverKey] = snapshot
        let toSave = snapshot
        lock.unlock()
        if persist {
            ioQueue.sync {
                var disk = toSave
                disk.folderSizes = Self.computeFolderSizes(entriesByDir: disk.entriesByDir)
                self.saveToDisk(disk)
            }
        }
    }

    public func renameEntry(serverKey: String, oldItem: RemoteItem, newPath: String, newName: String, persist: Bool = false) {
        let normOld = ListingParser.normalizeRemotePath(oldItem.path)
        let normNew = ListingParser.normalizeRemotePath(newPath)
        let parentDir = ListingParser.parentRemotePath(of: normOld)
        let newParentDir = ListingParser.parentRemotePath(of: normNew)
        let renamedItem = RemoteItem(
            name: newName,
            path: normNew,
            isDirectory: oldItem.isDirectory,
            isSymlink: oldItem.isSymlink,
            size: oldItem.size,
            modifiedAt: oldItem.modifiedAt,
            permissions: oldItem.permissions
        )
        let newParentPy = FuzzyMatcher.pinyinKeys(for: newParentDir)
        let newEntry = IndexedRemoteEntry(from: renamedItem, parentPinyinFull: newParentPy.full, parentPinyinInitials: newParentPy.initials)

        lock.lock()
        guard var snapshot = loadLocked(serverKey: serverKey) else {
            lock.unlock()
            return
        }
        if var oldList = snapshot.entriesByDir[parentDir] {
            let oldEntryID = oldItem.id
            if let exactIdx = oldList.firstIndex(where: { $0.id == oldEntryID }) {
                oldList.remove(at: exactIdx)
            } else if let fallbackIdx = oldList.firstIndex(where: { $0.path == normOld }) {
                oldList.remove(at: fallbackIdx)
            }
            snapshot.entriesByDir[parentDir] = oldList
        }
        var targetList = snapshot.entriesByDir[newParentDir] ?? []
        targetList.removeAll { $0.path == normNew }
        targetList.append(newEntry)
        snapshot.entriesByDir[newParentDir] = targetList

        if oldItem.isDirectory {
            let oldPrefix = normOld + "/"
            var moved: [String: [IndexedRemoteEntry]] = [:]
            for (dirKey, dirEntries) in snapshot.entriesByDir {
                if dirKey == normOld || dirKey.hasPrefix(oldPrefix) {
                    let rewrittenKey = normNew + String(dirKey.dropFirst(normOld.count))
                    let rewrittenPy = FuzzyMatcher.pinyinKeys(for: rewrittenKey)
                    let rewrittenEntries = dirEntries.map { e -> IndexedRemoteEntry in
                        let updatedPath = normNew + String(e.path.dropFirst(normOld.count))
                        let item = RemoteItem(
                            name: e.name,
                            rawNameBytes: e.rawNameBytes,
                            path: updatedPath,
                            isDirectory: e.isDirectory,
                            size: e.size,
                            modifiedAt: e.modifiedAt,
                            permissions: e.permissions
                        )
                        return IndexedRemoteEntry(from: item, parentPinyinFull: rewrittenPy.full, parentPinyinInitials: rewrittenPy.initials)
                    }
                    moved[rewrittenKey] = rewrittenEntries
                }
            }
            for k in Array(snapshot.entriesByDir.keys) where k == normOld || k.hasPrefix(oldPrefix) {
                snapshot.entriesByDir.removeValue(forKey: k)
            }
            for (k, v) in moved {
                snapshot.entriesByDir[k] = v
            }
        }
        snapshot.folderSizes = nil
        snapshot.updatedAt = Date()
        cache[serverKey] = snapshot
        let toSave = snapshot
        lock.unlock()
        if persist {
            ioQueue.sync {
                var disk = toSave
                disk.folderSizes = Self.computeFolderSizes(entriesByDir: disk.entriesByDir)
                self.saveToDisk(disk)
            }
        }
    }

    public func removeEntry(serverKey: String, item: RemoteItem, persist: Bool = true) {
        if item.isDirectory && !item.isSymlink {
            removeSubtree(serverKey: serverKey, pathPrefix: item.path, persist: persist)
            return
        }
        let normPath = ListingParser.normalizeRemotePath(item.path)
        let parentDir = ListingParser.parentRemotePath(of: normPath)
        let targetID = item.id
        lock.lock()
        guard var snapshot = loadLocked(serverKey: serverKey) else {
            lock.unlock()
            return
        }
        var removedCount = 0
        if var list = snapshot.entriesByDir[parentDir] {
            if let exactIdx = list.firstIndex(where: { $0.id == targetID }) {
                list.remove(at: exactIdx)
                removedCount = 1
            } else if let fallbackIdx = list.firstIndex(where: { $0.path == normPath }) {
                list.remove(at: fallbackIdx)
                removedCount = 1
            }
            snapshot.entriesByDir[parentDir] = list
        }
        if removedCount > 0, let curCount = snapshot.cachedItemCount {
            snapshot.cachedItemCount = max(0, curCount - removedCount)
        }
        snapshot.updatedAt = Date()
        if persist {
            snapshot.folderSizes = Self.computeFolderSizes(entriesByDir: snapshot.entriesByDir)
            cache[serverKey] = snapshot
            let toSave = snapshot
            lock.unlock()
            ioQueue.sync {
                self.saveToDisk(toSave)
            }
        } else {
            snapshot.folderSizes = nil
            cache[serverKey] = snapshot
            lock.unlock()
        }
    }

    public func removeSubtree(serverKey: String, pathPrefix: String, persist: Bool = true) {
        let normPrefix = ListingParser.normalizeRemotePath(pathPrefix)
        lock.lock()
        guard var snapshot = loadLocked(serverKey: serverKey) else {
            lock.unlock()
            return
        }
        let removed = removeSubtreeLocked(in: &snapshot, pathPrefix: normPrefix)
        if let curCount = snapshot.cachedItemCount {
            snapshot.cachedItemCount = max(0, curCount - removed)
        }
        snapshot.updatedAt = Date()
        if persist {
            snapshot.folderSizes = Self.computeFolderSizes(entriesByDir: snapshot.entriesByDir)
            cache[serverKey] = snapshot
            let toSave = snapshot
            lock.unlock()
            ioQueue.sync {
                self.saveToDisk(toSave)
            }
        } else {
            snapshot.folderSizes = nil
            cache[serverKey] = snapshot
            lock.unlock()
        }
    }

    public func isLoadedInMemory(serverKey: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return cache[serverKey] != nil
    }

    /// Returns cached folder sizes strictly from memory without triggering disk load or recursive recomputation.
    public func peekCachedFolderSizes(for serverKey: String) -> [String: Int64]? {
        lock.lock()
        defer { lock.unlock() }
        return cache[serverKey]?.folderSizes
    }

    public func folderSizes(for serverKey: String) -> [String: Int64] {
        lock.lock()
        guard let snapshot = loadLocked(serverKey: serverKey) else {
            lock.unlock()
            return [:]
        }
        if let cached = snapshot.folderSizes {
            lock.unlock()
            return cached
        }
        let entriesCopy = snapshot.entriesByDir
        let snapUpdatedAt = snapshot.updatedAt
        lock.unlock()

        let computed = Self.computeFolderSizes(entriesByDir: entriesCopy)
        lock.lock()
        if var latest = cache[serverKey], latest.folderSizes == nil, latest.updatedAt == snapUpdatedAt {
            latest.folderSizes = computed
            cache[serverKey] = latest
        }
        lock.unlock()
        return computed
    }

    public func folderSize(serverKey: String, path: String) -> Int64? {
        let norm = ListingParser.normalizeRemotePath(path)
        return folderSizes(for: serverKey)[norm]
    }

    public func folderSizesAsync(for serverKey: String) async -> [String: Int64] {
        await Task.detached(priority: .utility) { [weak self] in
            self?.folderSizes(for: serverKey) ?? [:]
        }.value
    }

    public func flush(serverKey: String) {
        lock.lock()
        pendingAsyncSaves.removeValue(forKey: serverKey)?.cancel()
        guard var snapshot = cache[serverKey] else {
            lock.unlock()
            return
        }
        if snapshot.folderSizes == nil {
            snapshot.folderSizes = Self.computeFolderSizes(entriesByDir: snapshot.entriesByDir)
            cache[serverKey] = snapshot
        }
        let toSave = snapshot
        lock.unlock()
        ioQueue.sync {
            self.saveToDisk(toSave)
        }
    }

    /// Debounced background disk write (8s window) so rapid indexing never queues dozens of 20MB JSON encodes.
    public func flushAsync(serverKey: String, debounceSeconds: TimeInterval = 8.0) {
        lock.lock()
        guard cache[serverKey] != nil else {
            lock.unlock()
            return
        }
        pendingAsyncSaves.removeValue(forKey: serverKey)?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.lock.lock()
            self.pendingAsyncSaves.removeValue(forKey: serverKey)
            guard var snapshot = self.cache[serverKey] else {
                self.lock.unlock()
                return
            }
            let needsCompute = (snapshot.folderSizes == nil)
            let entriesCopy = snapshot.entriesByDir
            let snapUpdated = snapshot.updatedAt
            self.lock.unlock()

            if needsCompute {
                let computed = Self.computeFolderSizes(entriesByDir: entriesCopy)
                self.lock.lock()
                if var latest = self.cache[serverKey], latest.folderSizes == nil, latest.updatedAt == snapUpdated {
                    latest.folderSizes = computed
                    self.cache[serverKey] = latest
                }
                snapshot = self.cache[serverKey] ?? snapshot
                snapshot.folderSizes = computed
                self.lock.unlock()
            }
            self.saveToDisk(snapshot)
        }
        pendingAsyncSaves[serverKey] = work
        lock.unlock()
        ioQueue.asyncAfter(deadline: .now() + debounceSeconds, execute: work)
    }

    public func flushAllPendingSaves() {
        lock.lock()
        let pendingKeys = Array(pendingAsyncSaves.keys)
        for work in pendingAsyncSaves.values {
            work.cancel()
        }
        pendingAsyncSaves.removeAll()
        lock.unlock()
        for key in pendingKeys {
            flush(serverKey: key)
        }
    }

    public func statsAsync(for serverKey: String) async -> RemoteIndexStats {
        await Task.detached(priority: .utility) { [weak self] in
            self?.stats(for: serverKey) ?? RemoteIndexStats(directoryCount: 0, itemCount: 0, updatedAt: nil)
        }.value
    }

    public func loadCheckpoint(for serverKey: String) -> RemoteIndexCheckpoint? {
        lock.lock()
        defer { lock.unlock() }
        guard var cp = loadLocked(serverKey: serverKey)?.checkpoint else { return nil }
        if (cp.schemaVersion ?? 1) < Self.currentCheckpointVersion && cp.isCompleted {
            cp.isCompleted = false
        }
        return cp
    }

    public func saveCheckpoint(_ checkpoint: RemoteIndexCheckpoint?, for serverKey: String, persist: Bool = true) {
        lock.lock()
        var snapshot = loadLocked(serverKey: serverKey)
            ?? RemoteIndexSnapshot(serverKey: serverKey, updatedAt: Date(), entriesByDir: [:], checkpoint: nil)
        snapshot.checkpoint = checkpoint
        snapshot.updatedAt = Date()
        cache[serverKey] = snapshot
        let toSave = snapshot
        lock.unlock()
        if persist {
            ioQueue.sync {
                var diskSnapshot = toSave
                if diskSnapshot.folderSizes == nil {
                    diskSnapshot.folderSizes = Self.computeFolderSizes(entriesByDir: diskSnapshot.entriesByDir)
                }
                self.saveToDisk(diskSnapshot)
            }
        }
    }

    public func stats(for serverKey: String) -> RemoteIndexStats {
        lock.lock()
        defer { lock.unlock() }
        guard let snapshot = loadLocked(serverKey: serverKey) else {
            return RemoteIndexStats(directoryCount: 0, itemCount: 0, updatedAt: nil)
        }
        let itemCount: Int
        if let cached = snapshot.cachedItemCount {
            itemCount = cached
        } else {
            let computed = snapshot.entriesByDir.values.reduce(0) { $0 + $1.count }
            var mutable = snapshot
            mutable.cachedItemCount = computed
            cache[serverKey] = mutable
            itemCount = computed
        }
        let cp = snapshot.checkpoint
        let pending = (cp?.phase1Queue.count ?? 0) + (cp?.phase2Queue.count ?? 0)
        let upgradedLegacyCompleted = (cp != nil)
            && ((cp?.schemaVersion ?? 1) < Self.currentCheckpointVersion)
            && (cp?.isCompleted == true)
        let completed = upgradedLegacyCompleted ? false : (cp?.isCompleted ?? false)
        let resumable = (cp != nil) && !completed && (
            upgradedLegacyCompleted || pending > 0 || (cp?.phase == 1 && cp?.priorityRoot != "/")
        )
        return RemoteIndexStats(
            directoryCount: snapshot.entriesByDir.count,
            itemCount: itemCount,
            updatedAt: snapshot.updatedAt,
            isCompleted: completed,
            hasResumableCheckpoint: resumable,
            pendingDirectoryCount: pending
        )
    }

    public func search(
        serverKey: String,
        query: String,
        preferredScopePrefix: String? = nil,
        scopePrefix: String? = nil,
        limit: Int = 250
    ) -> [IndexedRemoteEntry] {
        searchInternal(
            serverKey: serverKey,
            query: query,
            preferredScopePrefix: preferredScopePrefix,
            scopePrefix: scopePrefix,
            limit: limit
        ).entries
    }

    public func searchItems(
        serverKey: String,
        query: String,
        preferredScopePrefix: String? = nil,
        scopePrefix: String? = nil,
        limit: Int = 250
    ) -> [RemoteItem] {
        let result = searchInternal(
            serverKey: serverKey,
            query: query,
            preferredScopePrefix: preferredScopePrefix,
            scopePrefix: scopePrefix,
            limit: limit
        )
        return result.entries.map { entry in
            entry.toRemoteItem(calculatedSize: result.folderSizes[entry.path])
        }
    }

    private func searchInternal(
        serverKey: String,
        query: String,
        preferredScopePrefix: String?,
        scopePrefix: String?,
        limit: Int
    ) -> (entries: [IndexedRemoteEntry], folderSizes: [String: Int64]) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let prepared = FuzzyMatcher.prepare(trimmed) else { return ([], [:]) }

        lock.lock()
        guard let snapshot = loadLocked(serverKey: serverKey) else {
            lock.unlock()
            return ([], [:])
        }
        let cachedSizes = snapshot.folderSizes
        let entriesSnapshot = snapshot.entriesByDir
        let snapUpdatedAt = snapshot.updatedAt
        lock.unlock()

        let sizes: [String: Int64]
        if let cachedSizes {
            sizes = cachedSizes
        } else {
            let computed = Self.computeFolderSizes(entriesByDir: entriesSnapshot)
            lock.lock()
            if var latest = cache[serverKey], latest.folderSizes == nil, latest.updatedAt == snapUpdatedAt {
                latest.folderSizes = computed
                cache[serverKey] = latest
            }
            lock.unlock()
            sizes = computed
        }

        let normalizedScope: String?
        if let scopePrefix {
            let norm = ListingParser.normalizeRemotePath(scopePrefix)
            normalizedScope = (norm == "/") ? nil : norm
        } else {
            normalizedScope = nil
        }

        let normalizedPreferred: String?
        if let preferredScopePrefix {
            let norm = ListingParser.normalizeRemotePath(preferredScopePrefix)
            normalizedPreferred = (norm == "/") ? nil : norm
        } else {
            normalizedPreferred = nil
        }

        var seenPaths = Set<String>()
        var scored: [(entry: IndexedRemoteEntry, inPreferredScope: Bool, score: Int)] = []
        let queryLower = trimmed.lowercased()
        let queryHasASCIIAlnum = queryLower.utf8.contains { ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x61 && $0 <= 0x7A) }
        let tokenBytes = queryLower.split(whereSeparator: { $0.isWhitespace }).map { Array($0.utf8) }
        var parentPyCache: [String: (full: String, initials: String)] = [:]

        for entries in entriesSnapshot.values {
            for entry in entries {
                if let scope = normalizedScope {
                    let prefix = scope + "/"
                    if entry.path != scope && !entry.path.hasPrefix(prefix) {
                        continue
                    }
                }
                guard seenPaths.insert(entry.path).inserted else { continue }

                // Fast UTF-8 ASCII-folded substring check first; compute Pinyin lazily only when needed.
                let directHit = tokenBytes.allSatisfy {
                    Self.utf8ASCIIFoldedContains(haystack: entry.name, needleLowerBytes: $0) ||
                    Self.utf8ASCIIFoldedContains(haystack: entry.parentPath, needleLowerBytes: $0)
                }
                let pyFull: String
                let pyInit: String
                let pathPyFull: String
                let pathPyInit: String
                if directHit || !queryHasASCIIAlnum {
                    pyFull = entry.pinyinFull
                    pyInit = entry.pinyinInitials
                    pathPyFull = entry.pathPinyinFull
                    pathPyInit = entry.pathPinyinInitials
                } else {
                    if !entry.pinyinFull.isEmpty {
                        pyFull = entry.pinyinFull
                        pyInit = entry.pinyinInitials
                    } else if entry.name.utf8.contains(where: { $0 >= 0x80 }) {
                        let k = FuzzyMatcher.pinyinKeys(for: entry.name)
                        pyFull = k.full
                        pyInit = k.initials
                    } else {
                        pyFull = ""
                        pyInit = ""
                    }
                    if !entry.pathPinyinFull.isEmpty {
                        pathPyFull = entry.pathPinyinFull
                        pathPyInit = entry.pathPinyinInitials
                    } else if entry.parentPath.utf8.contains(where: { $0 >= 0x80 }) {
                        let pk: (full: String, initials: String)
                        if let cached = parentPyCache[entry.parentPath] {
                            pk = cached
                        } else {
                            let c = FuzzyMatcher.pinyinKeys(for: entry.parentPath)
                            parentPyCache[entry.parentPath] = c
                            pk = c
                        }
                        pathPyFull = pk.full + pyFull
                        pathPyInit = pk.initials + pyInit
                    } else {
                        pathPyFull = pyFull
                        pathPyInit = pyInit
                    }
                }

                if let s = FuzzyMatcher.score(
                    prepared: prepared,
                    name: entry.name,
                    path: entry.path,
                    pinyinFull: pyFull,
                    pinyinInitials: pyInit,
                    pathPinyinFull: pathPyFull,
                    pathPinyinInitials: pathPyInit
                ) {
                    let inPreferred: Bool
                    if let pref = normalizedPreferred {
                        inPreferred = (entry.path == pref || entry.path.hasPrefix(pref + "/"))
                    } else {
                        inPreferred = true
                    }
                    scored.append((entry, inPreferred, s))
                }
            }
        }

        scored.sort { lhs, rhs in
            if lhs.inPreferredScope != rhs.inPreferredScope { return lhs.inPreferredScope }
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return lhs.entry.name.localizedStandardCompare(rhs.entry.name) == .orderedAscending
        }
        return (Array(scored.prefix(max(1, limit)).map(\.entry)), sizes)
    }

    private func saveToDisk(_ snapshot: RemoteIndexSnapshot) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(snapshot) else { return }
        try? FileManager.default.createDirectory(at: baseDirectory, withIntermediateDirectories: true)
        try? data.write(to: fileURL(for: snapshot.serverKey), options: .atomic)
    }

    public func clear(serverKey: String) {
        lock.lock()
        cache.removeValue(forKey: serverKey)
        let url = fileURL(for: serverKey)
        lock.unlock()
        ioQueue.sync {
            try? FileManager.default.removeItem(at: url)
        }
    }

    // MARK: - Folder Size Aggregation & Pruning

    @discardableResult
    private func removeSubtreeLocked(in snapshot: inout RemoteIndexSnapshot, pathPrefix: String) -> Int {
        if pathPrefix == "/" {
            let removed = snapshot.entriesByDir.values.reduce(0) { $0 + $1.count }
            snapshot.entriesByDir.removeAll()
            return removed
        }
        let childPrefix = pathPrefix + "/"
        var removed = 0
        for key in Array(snapshot.entriesByDir.keys) {
            if key == pathPrefix || key.hasPrefix(childPrefix) {
                removed += snapshot.entriesByDir[key]?.count ?? 0
                snapshot.entriesByDir.removeValue(forKey: key)
            }
        }
        return removed
    }

    private static func utf8ASCIIFoldedContains(haystack: String, needleLowerBytes: [UInt8]) -> Bool {
        let nCount = needleLowerBytes.count
        if nCount == 0 { return true }
        var hay = haystack
        return hay.withUTF8 { hBuf in
            let hCount = hBuf.count
            if nCount > hCount { return false }
            let firstNeedle = needleLowerBytes[0]
            let limit = hCount - nCount
            var i = 0
            while i <= limit {
                var hb = hBuf[i]
                if hb >= 0x41 && hb <= 0x5A { hb &+= 0x20 }
                if hb == firstNeedle {
                    var matched = true
                    var j = 1
                    while j < nCount {
                        var b = hBuf[i &+ j]
                        if b >= 0x41 && b <= 0x5A { b &+= 0x20 }
                        if b != needleLowerBytes[j] {
                            matched = false
                            break
                        }
                        j &+= 1
                    }
                    if matched { return true }
                }
                i &+= 1
            }
            return false
        }
    }

    private static func computeFolderSizes(entriesByDir: [String: [IndexedRemoteEntry]]) -> [String: Int64] {
        var totals: [String: Int64] = [:]
        var hasKnownSize = Set<String>()

        // 1. Sum direct file bytes per crawled directory and propagate up all ancestors to "/".
        for (rawDir, entries) in entriesByDir {
            let dir = ListingParser.normalizeRemotePath(rawDir)
            var dirFileBytes: Int64 = 0
            var hasFiles = false
            for entry in entries where !entry.isDirectory {
                hasFiles = true
                dirFileBytes += max(0, entry.size)
            }
            guard hasFiles || dirFileBytes > 0 else { continue }

            var current = dir
            while true {
                totals[current, default: 0] += dirFileBytes
                hasKnownSize.insert(current)
                if current == "/" { break }
                current = ListingParser.parentRemotePath(of: current)
            }
        }

        // 2. Bottom-up pass: mark genuinely empty crawled directory subtrees as 0 B
        //    while leaving directories with un-crawled child directories unset (`nil` / "--").
        let sortedDirs: [(dir: String, depth: Int)] = entriesByDir.keys
            .map { raw in
                let d = ListingParser.normalizeRemotePath(raw)
                let depth = (d == "/") ? 0 : d.utf8.reduce(0) { $1 == 0x2F ? $0 + 1 : $0 }
                return (d, depth)
            }
            .sorted { $0.depth > $1.depth }

        var completeDirs = Set<String>()
        for item in sortedDirs {
            let dir = item.dir
            let entries = entriesByDir[dir] ?? []
            let childDirs = entries.filter(\.isDirectory)
            let allChildrenComplete = childDirs.allSatisfy { completeDirs.contains($0.path) }
            if allChildrenComplete {
                completeDirs.insert(dir)
                if !hasKnownSize.contains(dir) {
                    totals[dir] = 0
                }
            }
        }

        return totals
    }

    // MARK: - Persistence

    private func fileURL(for serverKey: String) -> URL {
        let digest = SHA256.hash(data: Data(serverKey.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return baseDirectory.appendingPathComponent("\(hex.prefix(24)).json")
    }

    private func loadLocked(serverKey: String) -> RemoteIndexSnapshot? {
        if let existing = cache[serverKey] {
            return existing
        }
        let url = fileURL(for: serverKey)
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard var decoded = try? decoder.decode(RemoteIndexSnapshot.self, from: data) else { return nil }
        if decoded.cachedItemCount == nil {
            decoded.cachedItemCount = decoded.entriesByDir.values.reduce(0) { $0 + $1.count }
        }
        if decoded.folderSizes == nil {
            decoded.folderSizes = Self.computeFolderSizes(entriesByDir: decoded.entriesByDir)
        }
        cache[serverKey] = decoded
        return decoded
    }
}
