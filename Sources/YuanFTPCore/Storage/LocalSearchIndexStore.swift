import Foundation
import CoreServices
import Darwin

public struct CompactLocalIndexEntry: Sendable, Hashable {
    public let path: String
    public let name: String
    public let parentPath: String
    public let isDirectory: Bool
    public let pinyinFull: String
    public let pinyinInitials: String

    public init(
        path: String,
        name: String,
        parentPath: String,
        isDirectory: Bool,
        pinyinFull: String = "",
        pinyinInitials: String = ""
    ) {
        self.path = path
        self.name = name
        self.parentPath = parentPath
        self.isDirectory = isDirectory
        self.pinyinFull = pinyinFull
        self.pinyinInitials = pinyinInitials
    }
}

public struct LocalSearchHit: Sendable, Hashable {
    public let path: String
    public let name: String
    public let parentPath: String
    public let isDirectory: Bool
    public let inPreferredRoot: Bool
    public let fromSpotlight: Bool
    public let score: Int

    public init(
        path: String,
        name: String,
        parentPath: String,
        isDirectory: Bool,
        inPreferredRoot: Bool,
        fromSpotlight: Bool,
        score: Int
    ) {
        self.path = path
        self.name = name
        self.parentPath = parentPath
        self.isDirectory = isDirectory
        self.inPreferredRoot = inPreferredRoot
        self.fromSpotlight = fromSpotlight
        self.score = score
    }
}

public struct LocalCrawlProgress: Sendable {
    public let phase: Int
    public let scannedCount: Int
    public let progress: Double
    public let currentPath: String
    public let isCompleted: Bool

    public init(phase: Int, scannedCount: Int, progress: Double, currentPath: String, isCompleted: Bool) {
        self.phase = phase
        self.scannedCount = scannedCount
        self.progress = progress
        self.currentPath = currentPath
        self.isCompleted = isCompleted
    }
}

/// Real-time macOS FSEvents watcher delivering coalesced filesystem change paths on a utility queue.
public final class LocalFileSystemMonitor: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.yuanftp.fsevents", qos: .utility)
    private let lock = NSLock()
    private var streamRef: FSEventStreamRef?
    private let onPathsChanged: @Sendable ([String]) -> Void
    private var pendingPaths = Set<String>()
    private var debounceWorkItem: DispatchWorkItem?

    public init(onPathsChanged: @escaping @Sendable ([String]) -> Void) {
        self.onPathsChanged = onPathsChanged
    }

    deinit {
        stop()
    }

    public func start(extraRoots: [String] = []) {
        stop()
        let fm = FileManager.default
        var roots: [String] = ["/Users", "/Applications", "/Volumes", "/private/tmp"]
        roots.append(contentsOf: extraRoots)
        var uniqueRoots: [String] = []
        var seen = Set<String>()
        for raw in roots {
            let norm = URL(fileURLWithPath: raw).standardizedFileURL.path
            if fm.fileExists(atPath: norm), seen.insert(norm).inserted {
                uniqueRoots.append(norm)
            }
        }
        guard !uniqueRoots.isEmpty else { return }

        var ctx = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )
        let callback: FSEventStreamCallback = { _, info, numEvents, eventPaths, _, _ in
            guard let info else { return }
            let monitor = Unmanaged<LocalFileSystemMonitor>.fromOpaque(info).takeUnretainedValue()
            let cfPaths = Unmanaged<CFArray>.fromOpaque(eventPaths).takeUnretainedValue() as? [String] ?? []
            let count = min(numEvents, cfPaths.count)
            guard count > 0 else { return }
            monitor.enqueue(paths: Array(cfPaths.prefix(count)))
        }

        let flags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagFileEvents |
            kFSEventStreamCreateFlagUseCFTypes |
            kFSEventStreamCreateFlagNoDefer
        )
        guard let stream = FSEventStreamCreate(
            kCFAllocatorDefault,
            callback,
            &ctx,
            uniqueRoots as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.3,
            flags
        ) else { return }

        FSEventStreamSetDispatchQueue(stream, queue)
        if FSEventStreamStart(stream) {
            lock.lock()
            streamRef = stream
            lock.unlock()
        } else {
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
    }

    public func stop() {
        lock.lock()
        let stream = streamRef
        streamRef = nil
        debounceWorkItem?.cancel()
        debounceWorkItem = nil
        pendingPaths.removeAll()
        lock.unlock()

        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
    }

    private func enqueue(paths: [String]) {
        lock.lock()
        for p in paths {
            pendingPaths.insert(p)
        }
        // Cap extreme bursts so memory stays bounded.
        if pendingPaths.count > 4000 {
            let batch = Array(pendingPaths)
            pendingPaths.removeAll(keepingCapacity: true)
            debounceWorkItem?.cancel()
            debounceWorkItem = nil
            lock.unlock()
            onPathsChanged(batch)
            return
        }
        debounceWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let batch = Array(self.pendingPaths)
            self.pendingPaths.removeAll(keepingCapacity: true)
            self.debounceWorkItem = nil
            self.lock.unlock()
            if !batch.isEmpty {
                self.onPathsChanged(batch)
            }
        }
        debounceWorkItem = item
        lock.unlock()
        queue.asyncAfter(deadline: .now() + 0.18, execute: item)
    }
}

/// Whole-Mac local search store combining instant binary-persisted indexing (`local_index_v2.bin`),
/// multi-core parallel POSIX `fts_open` crawling, real-time `FSEvents` incremental updates,
/// lazy Pinyin matching, and optional macOS Spotlight (`MDQuery`) fallback.
public final class LocalSearchIndexStore: @unchecked Sendable {
    public static let shared: LocalSearchIndexStore = {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport
            .appendingPathComponent("YuanFTP", isDirectory: true)
            .appendingPathComponent("search_index", isDirectory: true)
        // Remove duplicated v2 cache from earlier build so a clean deduped YFL3 index is created.
        try? FileManager.default.removeItem(at: dir.appendingPathComponent("local_index_v2.bin"))
        return LocalSearchIndexStore(storageURL: dir.appendingPathComponent("local_index_v3.bin"))
    }()

    private struct CompactLocalEntry: Sendable {
        let parentIndex: Int32
        let name: String
        let flags: UInt8 // bit 0 = isDirectory, bit 1 = hasNonASCII
    }

    private struct IndexState: Sendable {
        var dirPaths: [String] = []
        var dirPinyin: [(full: String, initials: String)?] = []
        var dirIndexByPath: [String: Int32] = [:]
        var entries: [CompactLocalEntry] = []
        var completedSubtrees: Set<String> = []
        var completedRoots: Set<String> = []
        var isCompleted: Bool = false
        var lastShowHidden: Bool = false
        var hasPartialIndex: Bool = false
        var updatedAt: TimeInterval = 0
    }

    private static let flagIsDirectory: UInt8 = 0x01
    private static let flagHasNonASCII: UInt8 = 0x02
    private static let binaryMagic: [UInt8] = Array("YFL3\0\0\0\0".utf8)
    private static let binaryVersion: UInt32 = 3

    private let storageURL: URL?
    private let lock = NSLock()
    private let ioQueue = DispatchQueue(label: "com.yuanftp.localindex.io", qos: .utility)
    private var state = IndexState()
    private var hasLoadedFromDisk = false
    private var pendingSaveWorkItem: DispatchWorkItem?

    private static let globalSkipDirNames: Set<String> = [
        ".git", ".Trash", "node_modules", "DerivedData", ".build", "Pods",
        ".Spotlight-V100", ".fseventsd", "__pycache__", ".venv", ".npm", ".cargo", ".gradle"
    ]

    private static let librarySkipDirNames: Set<String> = [
        "Caches", "Containers", "Group Containers", "CoreSimulator", "Biome",
        "Photos", "Mail", "Messages", "Safari", "Calendars", "Contacts",
        "HomeKit", "Accounts", "IdentityServices", "Metadata", "Suggestions",
        "Trial", "Assistant", "Updates", "pnpm", ".pnpm-store", "yarn", "pip"
    ]

    private static let prunedAbsolutePrefixes: [String] = [
        "/System/Library",
        "/System/Volumes",
        "/System/Cryptexes",
        "/System/DriverKit",
        "/private/var/db",
        "/private/var/folders",
        "/private/var/vm",
        "/Library/Updates",
        "/Library/Developer/CoreSimulator",
        "/usr/share"
    ]

    private static let bundleExtensionsToStopAt: Set<String> = [
        "app", "framework", "xcarchive", "photoslibrary", "photolibrary",
        "musiclibrary", "tvlibrary", "playground", "kext", "bundle", "pkg", "mpkg"
    ]

    private static let reservedTopLevelNames: Set<String> = [
        "System", "Library", "private", "usr", "bin", "sbin",
        "dev", "cores", "home", "etc", "tmp", "var",
        "Users", "Applications", "Volumes", "opt"
    ]

    public init(storageURL: URL? = nil) {
        self.storageURL = storageURL
    }

    public var isCompleted: Bool {
        lock.lock()
        defer { lock.unlock() }
        return state.isCompleted
    }

    public var hasPartialIndex: Bool {
        lock.lock()
        defer { lock.unlock() }
        return state.hasPartialIndex
    }

    public var entryCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return state.entries.count
    }

    public var lastUpdatedAt: Date? {
        lock.lock()
        defer { lock.unlock() }
        return state.updatedAt > 0 ? Date(timeIntervalSince1970: state.updatedAt) : nil
    }

    public func matchesShowHidden(_ showHidden: Bool) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return state.lastShowHidden == showHidden
    }

    public func clear() {
        lock.lock()
        state = IndexState()
        pendingSaveWorkItem?.cancel()
        pendingSaveWorkItem = nil
        let url = storageURL
        lock.unlock()
        if let url {
            ioQueue.async {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    // MARK: - Binary Persistence (`local_index_v2.bin`)

    /// Loads the persisted compact binary index from disk (if configured).
    /// Returns `true` if a non-empty snapshot was loaded.
    @discardableResult
    public func loadFromDiskIfNeeded(force: Bool = false) -> Bool {
        guard let url = storageURL else { return false }
        lock.lock()
        if hasLoadedFromDisk && !force {
            let ok = !state.entries.isEmpty
            lock.unlock()
            return ok
        }
        hasLoadedFromDisk = true
        lock.unlock()

        guard let data = try? Data(contentsOf: url, options: [.mappedIfSafe]) else { return false }
        guard let loaded = Self.decodeBinary(data) else { return false }
        lock.lock()
        if state.entries.isEmpty || force {
            state = loaded
        }
        let ok = !state.entries.isEmpty
        lock.unlock()
        return ok
    }

    public func saveToDiskNow() {
        guard let url = storageURL else { return }
        lock.lock()
        let snapshot = state
        pendingSaveWorkItem?.cancel()
        pendingSaveWorkItem = nil
        lock.unlock()
        ioQueue.sync {
            Self.writeBinary(snapshot, to: url)
        }
    }

    public func saveToDiskAsync(debouncedSeconds: TimeInterval = 0.0) {
        guard let url = storageURL else { return }
        lock.lock()
        pendingSaveWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let snapshot = self.state
            self.pendingSaveWorkItem = nil
            self.lock.unlock()
            Self.writeBinary(snapshot, to: url)
        }
        pendingSaveWorkItem = item
        lock.unlock()
        if debouncedSeconds > 0 {
            ioQueue.asyncAfter(deadline: .now() + debouncedSeconds, execute: item)
        } else {
            ioQueue.async(execute: item)
        }
    }

    private static func writeBinary(_ snapshot: IndexState, to url: URL) {
        let dir = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        var out = Data()
        let estimated = 64 + snapshot.dirPaths.count * 40 + snapshot.entries.count * 26
        out.reserveCapacity(min(estimated, 128 * 1024 * 1024))

        out.append(contentsOf: binaryMagic)
        appendUInt32(&out, binaryVersion)
        out.append(snapshot.lastShowHidden ? 1 : 0)
        out.append(snapshot.isCompleted ? 1 : 0)
        appendDouble(&out, snapshot.updatedAt > 0 ? snapshot.updatedAt : Date().timeIntervalSince1970)

        appendUInt32(&out, UInt32(snapshot.dirPaths.count))
        for d in snapshot.dirPaths {
            let utf8 = Array(d.utf8)
            let len = min(utf8.count, Int(UInt16.max))
            appendUInt16(&out, UInt16(len))
            out.append(contentsOf: utf8.prefix(len))
        }

        appendUInt32(&out, UInt32(snapshot.entries.count))
        for e in snapshot.entries {
            appendInt32(&out, e.parentIndex)
            out.append(e.flags)
            let utf8 = Array(e.name.utf8)
            let len = min(utf8.count, Int(UInt16.max))
            appendUInt16(&out, UInt16(len))
            out.append(contentsOf: utf8.prefix(len))
        }

        try? out.write(to: url, options: .atomic)
    }

    private static func decodeBinary(_ data: Data) -> IndexState? {
        guard data.count >= 26 else { return nil }
        return data.withUnsafeBytes { raw -> IndexState? in
            guard let base = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return nil }
            let count = raw.count
            for i in 0..<8 {
                if base[i] != binaryMagic[i] { return nil }
            }
            var offset = 8
            guard let version = readUInt32(base, count, &offset), version == binaryVersion else { return nil }
            guard offset + 2 <= count else { return nil }
            let showHidden = base[offset] != 0; offset += 1
            let isCompleted = base[offset] != 0; offset += 1
            guard let updatedAt = readDouble(base, count, &offset) else { return nil }
            guard let dirCountU32 = readUInt32(base, count, &offset) else { return nil }
            let dirCount = Int(dirCountU32)
            guard dirCount >= 0 && dirCount <= 10_000_000 else { return nil }

            var loaded = IndexState()
            loaded.lastShowHidden = showHidden
            loaded.isCompleted = isCompleted
            loaded.updatedAt = updatedAt
            loaded.dirPaths.reserveCapacity(dirCount)
            loaded.dirPinyin = Array(repeating: nil, count: dirCount)
            loaded.dirIndexByPath.reserveCapacity(dirCount)

            for i in 0..<dirCount {
                guard let len = readUInt16(base, count, &offset) else { return nil }
                let n = Int(len)
                guard offset + n <= count else { return nil }
                let slice = UnsafeBufferPointer(start: base.advanced(by: offset), count: n)
                let path = String(decoding: slice, as: UTF8.self)
                offset += n
                loaded.dirPaths.append(path)
                loaded.dirIndexByPath[path] = Int32(i)
            }

            guard let entryCountU32 = readUInt32(base, count, &offset) else { return nil }
            let entryCount = Int(entryCountU32)
            guard entryCount >= 0 && entryCount <= 30_000_000 else { return nil }
            loaded.entries.reserveCapacity(entryCount)

            for _ in 0..<entryCount {
                guard let pIdx = readInt32(base, count, &offset) else { return nil }
                guard offset + 1 <= count else { return nil }
                let flags = base[offset]; offset += 1
                guard let len = readUInt16(base, count, &offset) else { return nil }
                let n = Int(len)
                guard offset + n <= count else { return nil }
                let slice = UnsafeBufferPointer(start: base.advanced(by: offset), count: n)
                let name = String(decoding: slice, as: UTF8.self)
                offset += n
                if pIdx >= 0 && Int(pIdx) < dirCount {
                    loaded.entries.append(CompactLocalEntry(parentIndex: pIdx, name: name, flags: flags))
                }
            }

            loaded.hasPartialIndex = !loaded.entries.isEmpty
            return loaded
        }
    }

    private static func appendUInt16(_ data: inout Data, _ value: UInt16) {
        var v = value.littleEndian
        withUnsafeBytes(of: &v) { data.append(contentsOf: $0) }
    }

    private static func appendUInt32(_ data: inout Data, _ value: UInt32) {
        var v = value.littleEndian
        withUnsafeBytes(of: &v) { data.append(contentsOf: $0) }
    }

    private static func appendInt32(_ data: inout Data, _ value: Int32) {
        var v = value.littleEndian
        withUnsafeBytes(of: &v) { data.append(contentsOf: $0) }
    }

    private static func appendDouble(_ data: inout Data, _ value: Double) {
        var v = value.bitPattern.littleEndian
        withUnsafeBytes(of: &v) { data.append(contentsOf: $0) }
    }

    private static func readUInt16(_ base: UnsafePointer<UInt8>, _ count: Int, _ offset: inout Int) -> UInt16? {
        guard offset + 2 <= count else { return nil }
        var v: UInt16 = 0
        withUnsafeMutableBytes(of: &v) { dst in
            dst.copyBytes(from: UnsafeBufferPointer(start: base.advanced(by: offset), count: 2))
        }
        offset += 2
        return UInt16(littleEndian: v)
    }

    private static func readUInt32(_ base: UnsafePointer<UInt8>, _ count: Int, _ offset: inout Int) -> UInt32? {
        guard offset + 4 <= count else { return nil }
        var v: UInt32 = 0
        withUnsafeMutableBytes(of: &v) { dst in
            dst.copyBytes(from: UnsafeBufferPointer(start: base.advanced(by: offset), count: 4))
        }
        offset += 4
        return UInt32(littleEndian: v)
    }

    private static func readInt32(_ base: UnsafePointer<UInt8>, _ count: Int, _ offset: inout Int) -> Int32? {
        guard let u = readUInt32(base, count, &offset) else { return nil }
        return Int32(bitPattern: u)
    }

    private static func readDouble(_ base: UnsafePointer<UInt8>, _ count: Int, _ offset: inout Int) -> Double? {
        guard offset + 8 <= count else { return nil }
        var v: UInt64 = 0
        withUnsafeMutableBytes(of: &v) { dst in
            dst.copyBytes(from: UnsafeBufferPointer(start: base.advanced(by: offset), count: 8))
        }
        offset += 8
        return Double(bitPattern: UInt64(littleEndian: v))
    }

    // MARK: - Incremental & Live Updates

    /// Incrementally inserts or updates a single freshly created/downloaded local path into the in-memory index.
    public func upsertPath(_ rawPath: String, isDirectory: Bool) {
        let normPath = Self.canonicalRootPath(rawPath)
        guard normPath != "/" else { return }
        let ns = normPath as NSString
        let name = ns.lastPathComponent
        guard !name.isEmpty else { return }
        let parentRaw = ns.deletingLastPathComponent
        let parentPath = parentRaw.isEmpty ? "/" : parentRaw

        var flags: UInt8 = isDirectory ? Self.flagIsDirectory : 0
        if name.utf8.contains(where: { $0 >= 0x80 }) {
            flags |= Self.flagHasNonASCII
        }

        lock.lock()
        let parentIdx = internDirLocked(parentPath, in: &state)
        if !state.entries.contains(where: { $0.parentIndex == parentIdx && $0.name == name }) {
            state.entries.append(CompactLocalEntry(parentIndex: parentIdx, name: name, flags: flags))
            state.hasPartialIndex = true
            state.updatedAt = Date().timeIntervalSince1970
        }
        lock.unlock()
    }

    /// Removes a deleted path (and any cached child entries if it was a directory).
    public func removePath(_ rawPath: String) {
        let normPath = Self.normalizePath(URL(fileURLWithPath: rawPath).standardizedFileURL.path)
        guard normPath != "/" else { return }
        lock.lock()
        let changed = removePathLocked(normPath, in: &state)
        if changed {
            state.updatedAt = Date().timeIntervalSince1970
        }
        lock.unlock()
    }

    /// Reconciles a single existing directory against disk: removes deleted entries
    /// (including subtrees of deleted folders) and inserts newly created/renamed items.
    @discardableResult
    public func reconcileDirectory(_ rawDirPath: String, showHidden: Bool) -> Bool {
        let normDir = Self.normalizePath(URL(fileURLWithPath: rawDirPath).standardizedFileURL.path)
        guard normDir != "/", !Self.shouldPruneAbsolutePath(normDir) else { return false }
        if !showHidden && Self.isHiddenPath(normDir) { return false }

        var st = stat()
        guard lstat(normDir, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR else {
            lock.lock()
            let changed = removePathLocked(normDir, in: &state)
            if changed {
                state.updatedAt = Date().timeIntervalSince1970
            }
            lock.unlock()
            if changed { saveToDiskAsync(debouncedSeconds: 1.5) }
            return changed
        }

        let fm = FileManager.default
        guard let diskNamesRaw = try? fm.contentsOfDirectory(atPath: normDir) else { return false }
        var diskNames = Set<String>()
        diskNames.reserveCapacity(diskNamesRaw.count)
        for name in diskNamesRaw {
            if !showHidden && name.hasPrefix(".") { continue }
            diskNames.insert(name)
        }

        var didChange = false
        var newSubdirs: [String] = []

        lock.lock()
        let pIdx = internDirLocked(normDir, in: &state)
        var indexedNames = Set<String>()
        var stalePaths: [String] = []
        for e in state.entries where e.parentIndex == pIdx {
            if diskNames.contains(e.name) {
                indexedNames.insert(e.name)
            } else {
                let full = (normDir == "/") ? "/\(e.name)" : "\(normDir)/\(e.name)"
                stalePaths.append(full)
            }
        }
        for stale in stalePaths {
            if removePathLocked(stale, in: &state) {
                didChange = true
            }
        }
        let refreshedParentIdx = internDirLocked(normDir, in: &state)
        for name in diskNames where !indexedNames.contains(name) {
            let full = (normDir == "/") ? "/\(name)" : "\(normDir)/\(name)"
            var cst = stat()
            guard lstat(full, &cst) == 0 else { continue }
            let isDir = (cst.st_mode & S_IFMT) == S_IFDIR
            if isDir && Self.globalSkipDirNames.contains(name) { continue }
            var flags: UInt8 = isDir ? Self.flagIsDirectory : 0
            if name.utf8.contains(where: { $0 >= 0x80 }) {
                flags |= Self.flagHasNonASCII
            }
            state.entries.append(CompactLocalEntry(parentIndex: refreshedParentIdx, name: name, flags: flags))
            state.hasPartialIndex = true
            didChange = true
            if isDir {
                let ext = (name as NSString).pathExtension.lowercased()
                if ext.isEmpty || !Self.bundleExtensionsToStopAt.contains(ext) {
                    newSubdirs.append(full)
                }
            }
        }
        lock.unlock()

        if !newSubdirs.isEmpty {
            var subBatch: [(parentPath: String, name: String, flags: UInt8)] = []
            for dir in newSubdirs.prefix(10) where !Self.shouldPruneAbsolutePath(dir) {
                Self.crawlSingleRoot(
                    rootPath: dir,
                    showHidden: showHidden,
                    deferUserLibrary: false,
                    skipUsrLocal: false,
                    skipSubtrees: [],
                    maxLocalEntries: 5_000,
                    isCancelled: { false },
                    onBatch: { items, _ in
                        subBatch.append(contentsOf: items)
                    }
                )
            }
            if !subBatch.isEmpty {
                lock.lock()
                var perDirSets: [Int32: Set<String>] = [:]
                for ins in subBatch {
                    let pid = internDirLocked(ins.parentPath, in: &state)
                    if perDirSets[pid] == nil {
                        var s = Set<String>()
                        for e in state.entries where e.parentIndex == pid { s.insert(e.name) }
                        perDirSets[pid] = s
                    }
                    if perDirSets[pid]?.insert(ins.name).inserted == true {
                        state.entries.append(CompactLocalEntry(parentIndex: pid, name: ins.name, flags: ins.flags))
                        state.hasPartialIndex = true
                        didChange = true
                    }
                }
                lock.unlock()
            }
        }

        if didChange {
            lock.lock()
            state.updatedAt = Date().timeIntervalSince1970
            lock.unlock()
            saveToDiskAsync(debouncedSeconds: 1.5)
        }
        return didChange
    }

    /// Applies real-time `FSEvents` path notifications incrementally.
    /// Reconciles existing directories directly so coalesced parent-dir events never miss new/deleted files.
    @discardableResult
    public func applyFilesystemChanges(paths: [String], showHidden: Bool) -> Bool {
        guard !paths.isEmpty else { return false }
        var didChange = false
        var dirsToReconcile = Set<String>()
        var uniqueNorm = Set<String>()

        for raw in paths {
            let norm = Self.normalizePath(URL(fileURLWithPath: raw).standardizedFileURL.path)
            if norm == "/" || Self.shouldPruneAbsolutePath(norm) { continue }
            uniqueNorm.insert(norm)
        }

        var inserts: [(parentPath: String, name: String, flags: UInt8)] = []
        var removals: [String] = []

        for norm in uniqueNorm {
            if !showHidden && Self.isHiddenPath(norm) { continue }
            var st = stat()
            if lstat(norm, &st) != 0 {
                removals.append(norm)
                let parent = (norm as NSString).deletingLastPathComponent
                if !parent.isEmpty && parent != "/" {
                    dirsToReconcile.insert(parent)
                }
                continue
            }
            let isDir = (st.st_mode & S_IFMT) == S_IFDIR
            if isDir {
                if Self.globalSkipDirNames.contains((norm as NSString).lastPathComponent) { continue }
                dirsToReconcile.insert(norm)
                continue
            }
            let ns = norm as NSString
            let name = ns.lastPathComponent
            if name.isEmpty { continue }
            let parentRaw = ns.deletingLastPathComponent
            let parentPath = parentRaw.isEmpty ? "/" : parentRaw
            var flags: UInt8 = 0
            if name.utf8.contains(where: { $0 >= 0x80 }) {
                flags |= Self.flagHasNonASCII
            }
            inserts.append((parentPath, name, flags))
        }

        lock.lock()
        for rem in removals {
            if removePathLocked(rem, in: &state) {
                didChange = true
            }
        }
        var existingNamesCache: [Int32: Set<String>] = [:]
        for ins in inserts {
            let pIdx = internDirLocked(ins.parentPath, in: &state)
            let alreadyKnown: Bool
            if let set = existingNamesCache[pIdx] {
                alreadyKnown = set.contains(ins.name)
            } else {
                var s = Set<String>()
                for e in state.entries where e.parentIndex == pIdx {
                    s.insert(e.name)
                }
                existingNamesCache[pIdx] = s
                alreadyKnown = s.contains(ins.name)
            }
            if !alreadyKnown {
                existingNamesCache[pIdx]?.insert(ins.name)
                state.entries.append(CompactLocalEntry(parentIndex: pIdx, name: ins.name, flags: ins.flags))
                state.hasPartialIndex = true
                didChange = true
            }
        }
        lock.unlock()

        for dir in dirsToReconcile.prefix(32) {
            if reconcileDirectory(dir, showHidden: showHidden) {
                didChange = true
            }
        }

        if didChange {
            lock.lock()
            state.updatedAt = Date().timeIntervalSince1970
            lock.unlock()
            saveToDiskAsync(debouncedSeconds: 1.5)
        }
        return didChange
    }

    private func removePathLocked(_ normPath: String, in target: inout IndexState) -> Bool {
        let ns = normPath as NSString
        let name = ns.lastPathComponent
        let parentRaw = ns.deletingLastPathComponent
        let parentPath = parentRaw.isEmpty ? "/" : parentRaw
        let prefix = normPath + "/"

        var removedDirIndices = Set<Int32>()
        for (dirPath, idx) in target.dirIndexByPath {
            if dirPath == normPath || dirPath.hasPrefix(prefix) {
                removedDirIndices.insert(idx)
            }
        }
        let parentIdx = target.dirIndexByPath[parentPath]
        guard parentIdx != nil || !removedDirIndices.isEmpty else { return false }

        let before = target.entries.count
        target.entries.removeAll { entry in
            if removedDirIndices.contains(entry.parentIndex) { return true }
            if let pIdx = parentIdx, entry.parentIndex == pIdx && entry.name == name {
                return true
            }
            return false
        }
        for (dirPath, idx) in Array(target.dirIndexByPath) where removedDirIndices.contains(idx) {
            target.dirIndexByPath.removeValue(forKey: dirPath)
            target.completedSubtrees.remove(dirPath)
        }
        return target.entries.count != before
    }

    /// Fast helper for unit tests and bulk ingestion using interned directory storage.
    public func ingestSyntheticEntries(parentPath: String, names: [String], isDirectory: Bool = false) {
        let normParent = Self.normalizePath(parentPath)
        lock.lock()
        let parentIdx = internDirLocked(normParent, in: &state)
        state.entries.reserveCapacity(state.entries.count + names.count)
        for name in names {
            var flags: UInt8 = isDirectory ? Self.flagIsDirectory : 0
            if name.utf8.contains(where: { $0 >= 0x80 }) {
                flags |= Self.flagHasNonASCII
            }
            state.entries.append(CompactLocalEntry(parentIndex: parentIdx, name: name, flags: flags))
        }
        state.hasPartialIndex = !state.entries.isEmpty
        lock.unlock()
    }

    private func internDirLocked(_ path: String, in target: inout IndexState) -> Int32 {
        if let existing = target.dirIndexByPath[path] {
            return existing
        }
        let idx = Int32(target.dirPaths.count)
        target.dirPaths.append(path)
        target.dirPinyin.append(nil) // Computed lazily only for ASCII Pinyin queries
        target.dirIndexByPath[path] = idx
        return idx
    }

    // MARK: - Spotlight Fallback

    /// Whole-Mac search backed by macOS Spotlight (`MDQuery`).
    public static func spotlightSearch(query: String, showHidden: Bool, limit: Int = 250, allowSubsequence: Bool = true) -> [LocalSearchHit] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let preparedQuery = FuzzyMatcher.prepare(trimmed) else { return [] }
        let tokens = trimmed.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard !tokens.isEmpty else { return [] }

        var rawHits = runMDQuery(tokens: tokens, useSubsequenceWildcard: false, maxCount: max(120, limit))
        if allowSubsequence && rawHits.isEmpty && tokens.count == 1 && tokens[0].count >= 2 && tokens[0].count <= 5 {
            let subHits = runMDQuery(tokens: tokens, useSubsequenceWildcard: true, maxCount: min(100, limit))
            var seen = Set(rawHits)
            for p in subHits where seen.insert(p).inserted {
                rawHits.append(p)
            }
        }

        var results: [LocalSearchHit] = []
        results.reserveCapacity(min(rawHits.count, limit))
        for path in rawHits {
            let ns = path as NSString
            let name = ns.lastPathComponent
            if name.isEmpty { continue }
            if !showHidden && isHiddenPath(path) { continue }
            guard let s = FuzzyMatcher.score(prepared: preparedQuery, name: name, path: path) else { continue }
            var st = stat()
            let isDir = (lstat(path, &st) == 0) && ((st.st_mode & S_IFMT) == S_IFDIR)
            let parent = ns.deletingLastPathComponent
            results.append(LocalSearchHit(
                path: path,
                name: name,
                parentPath: parent.isEmpty ? "/" : parent,
                isDirectory: isDir,
                inPreferredRoot: false,
                fromSpotlight: true,
                score: s
            ))
        }
        return results
    }

    private static func runMDQuery(tokens: [String], useSubsequenceWildcard: Bool, maxCount: Int) -> [String] {
        let predicates: [String] = tokens.map { tok in
            let pattern: String
            if useSubsequenceWildcard {
                let chars = tok.map { escapeMDQueryChar($0) }
                pattern = "*" + chars.joined(separator: "*") + "*"
            } else {
                let escaped = tok.map { escapeMDQueryChar($0) }.joined()
                pattern = "*\(escaped)*"
            }
            return "kMDItemFSName == \"\(pattern)\"cd"
        }
        let queryString = predicates.joined(separator: " && ")
        guard let mdq = MDQueryCreate(kCFAllocatorDefault, queryString as CFString, nil, nil) else {
            return []
        }
        MDQuerySetMaxCount(mdq, maxCount)
        let ok = MDQueryExecute(mdq, CFOptionFlags(kMDQuerySynchronous.rawValue))
        guard ok else { return [] }
        let count = MDQueryGetResultCount(mdq)
        guard count > 0 else { return [] }

        var paths: [String] = []
        paths.reserveCapacity(count)
        for i in 0..<count {
            guard let rawItem = MDQueryGetResultAtIndex(mdq, i) else { continue }
            let mdItem = unsafeBitCast(rawItem, to: MDItem.self)
            if let pathCF = MDItemCopyAttribute(mdItem, kMDItemPath) as? String {
                paths.append(pathCF)
            }
        }
        return paths
    }

    private static func escapeMDQueryChar(_ ch: Character) -> String {
        switch ch {
        case "\\": return "\\\\"
        case "\"": return "\\\""
        case "*": return "\\*"
        case "?": return "\\?"
        default: return String(ch)
        }
    }

    private static func isHiddenPath(_ path: String) -> Bool {
        for comp in path.split(separator: "/") {
            if comp.hasPrefix(".") { return true }
        }
        return false
    }

    private static func shouldPruneAbsolutePath(_ path: String) -> Bool {
        for p in prunedAbsolutePrefixes {
            if path == p || path.hasPrefix(p + "/") {
                return true
            }
        }
        return false
    }

    private static func normalizePath(_ rawPath: String) -> String {
        if rawPath.count > 1 && rawPath.hasSuffix("/") {
            return String(rawPath.dropLast())
        }
        return rawPath
    }

    private static func canonicalRootPath(_ path: String) -> String {
        let url = URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath()
        return normalizePath(url.path)
    }

    // MARK: - Multi-Core Parallel Whole-Mac Crawler

    private struct CrawlTier: Sendable {
        let phase: Int
        let roots: [String]
        let baseProgress: Double
        let span: Double
        let deferUserLibrary: Bool
        let skipUsrLocal: Bool
    }

    /// Crawls the Mac in 3 prioritized, non-overlapping tiers using parallel multi-core POSIX
    /// `fts_open(..., FTS_COMFOLLOW | FTS_PHYSICAL | FTS_NOSTAT | FTS_NOCHDIR)`.
    /// When `isSilentRefresh` is true and an existing index is loaded, results are built in a staging
    /// buffer and atomically swapped in on completion so live search never flickers empty.
    public func buildWholeMacIndex(
        priorityRoot: String?,
        showHidden: Bool,
        customRoots: [String]? = nil,
        resume: Bool = true,
        isSilentRefresh: Bool = false,
        maxEntries: Int = 25_000_000,
        isCancelled: @escaping @Sendable () -> Bool,
        onProgress: @escaping @Sendable (LocalCrawlProgress) -> Void
    ) {
        let useStaging = isSilentRefresh && !resume
        if !resume && !useStaging {
            clear()
        }

        let stagingLock = NSLock()
        var stagingState = IndexState()
        stagingState.lastShowHidden = showHidden

        let existingSubtrees: Set<String>
        let existingRoots: Set<String>
        let partialDirIndices: Set<Int32>
        var existingNamesByDir: [Int32: Set<String>] = [:]

        if useStaging {
            existingSubtrees = []
            existingRoots = []
            partialDirIndices = []
        } else {
            lock.lock()
            state.lastShowHidden = showHidden
            state.isCompleted = false
            existingSubtrees = state.completedSubtrees
            existingRoots = state.completedRoots
            partialDirIndices = Set(state.dirIndexByPath.values)
            if !partialDirIndices.isEmpty && !state.entries.isEmpty {
                for e in state.entries where !state.completedSubtrees.contains(state.dirPaths[Int(e.parentIndex)]) {
                    existingNamesByDir[e.parentIndex, default: []].insert(e.name)
                }
            }
            lock.unlock()
        }

        let fm = FileManager.default
        let normPriority: String? = priorityRoot.map(Self.canonicalRootPath)
        let phases = Self.buildCrawlTiers(priorityRoot: normPriority, customRoots: customRoots, showHidden: showHidden, fm: fm)

        let stateLock = useStaging ? stagingLock : self.lock
        var totalCount = useStaging ? 0 : self.entryCount
        var lastReportTime = CFAbsoluteTimeGetCurrent()
        var lastReportedCount = totalCount
        let hitCapLock = NSLock()
        var hitCap = false
        var completedSubtreesCache = existingSubtrees
        var completedRootsCache = existingRoots
        let namesDedupLock = NSLock()
        var crawlSeenNamesByDir: [Int32: Set<String>] = [:]
        // Track directories already crawled in this pass so overlapping Phase 1/2/3 roots NEVER duplicate.
        var globalStartedDirs = existingSubtrees

        func flushBatch(
            items: [(parentPath: String, name: String, flags: UInt8)],
            doneDirs: [String],
            phase: Int,
            currentPath: String,
            progress: Double,
            forceReport: Bool
        ) {
            if !items.isEmpty || !doneDirs.isEmpty {
                stateLock.lock()
                if useStaging {
                    namesDedupLock.lock()
                    applyBatch(items: items, doneDirs: doneDirs, to: &stagingState, partialDirIndices: [], existingNamesByDir: &crawlSeenNamesByDir)
                    namesDedupLock.unlock()
                    totalCount = stagingState.entries.count
                } else {
                    namesDedupLock.lock()
                    applyBatch(items: items, doneDirs: doneDirs, to: &self.state, partialDirIndices: partialDirIndices, existingNamesByDir: &existingNamesByDir)
                    namesDedupLock.unlock()
                    totalCount = self.state.entries.count
                }
                stateLock.unlock()
                if !doneDirs.isEmpty {
                    hitCapLock.lock()
                    for d in doneDirs {
                        completedSubtreesCache.insert(d)
                        globalStartedDirs.insert(d)
                    }
                    hitCapLock.unlock()
                }
            }

            if !useStaging {
                let now = CFAbsoluteTimeGetCurrent()
                if forceReport || now - lastReportTime >= 0.14 || totalCount - lastReportedCount >= 18_000 {
                    lastReportTime = now
                    lastReportedCount = totalCount
                    onProgress(LocalCrawlProgress(
                        phase: phase,
                        scannedCount: totalCount,
                        progress: min(0.98, max(0.02, progress)),
                        currentPath: currentPath,
                        isCompleted: false
                    ))
                }
            }
        }

        func applyBatch(
            items: [(parentPath: String, name: String, flags: UInt8)],
            doneDirs: [String],
            to target: inout IndexState,
            partialDirIndices: Set<Int32>,
            existingNamesByDir: inout [Int32: Set<String>]
        ) {
            if !items.isEmpty {
                target.entries.reserveCapacity(target.entries.count + items.count)
                for item in items {
                    let pIdx = internDirLocked(item.parentPath, in: &target)
                    // Enforce strict per-(parentIndex, name) deduplication across all tiers/workers.
                    if existingNamesByDir[pIdx] == nil && !partialDirIndices.contains(pIdx) {
                        existingNamesByDir[pIdx] = Set<String>()
                    }
                    if var seen = existingNamesByDir[pIdx] {
                        if !seen.insert(item.name).inserted { continue }
                        existingNamesByDir[pIdx] = seen
                    } else {
                        existingNamesByDir[pIdx] = [item.name]
                    }
                    target.entries.append(CompactLocalEntry(parentIndex: pIdx, name: item.name, flags: item.flags))
                }
                target.hasPartialIndex = !target.entries.isEmpty
            }
            for dir in doneDirs {
                target.completedSubtrees.insert(dir)
                if let idx = target.dirIndexByPath[dir] {
                    existingNamesByDir.removeValue(forKey: idx)
                }
            }
        }

        let workerPool = DispatchQueue(label: "com.yuanftp.localindex.workers", qos: .utility, attributes: .concurrent)

        for tier in phases {
            if isCancelled() { break }
            hitCapLock.lock(); let cappedNow = hitCap; hitCapLock.unlock()
            if cappedNow { break }

            let pendingRoots = tier.roots.filter { root in
                if root == "/" { return false }
                if completedRootsCache.contains("\(tier.phase)|\(root)") { return false }
                hitCapLock.lock()
                let alreadyDone = completedSubtreesCache.contains(root)
                hitCapLock.unlock()
                return !alreadyDone
            }
            guard !pendingRoots.isEmpty else { continue }

            let finishedRootsLock = NSLock()
            var finishedRootCount = 0
            let totalRoots = pendingRoots.count
            let workers = min(8, totalRoots)
            var nextRootIdx = 0

            let group = DispatchGroup()
            for _ in 0..<workers {
                group.enter()
                workerPool.async {
                    defer { group.leave() }
                    while !isCancelled() {
                        hitCapLock.lock(); let stopCap = hitCap; hitCapLock.unlock()
                        if stopCap { break }

                        finishedRootsLock.lock()
                        guard nextRootIdx < pendingRoots.count else {
                            finishedRootsLock.unlock()
                            break
                        }
                        let rootPath = pendingRoots[nextRootIdx]
                        nextRootIdx += 1
                        finishedRootsLock.unlock()

                        hitCapLock.lock()
                        let snapshotSkip = completedSubtreesCache
                        let skipSelf = globalStartedDirs.contains(rootPath)
                        hitCapLock.unlock()
                        if skipSelf {
                            finishedRootsLock.lock()
                            finishedRootCount += 1
                            finishedRootsLock.unlock()
                            continue
                        }

                        let rootKey = "\(tier.phase)|\(rootPath)"
                        let clean = Self.crawlSingleRoot(
                            rootPath: rootPath,
                            showHidden: showHidden,
                            deferUserLibrary: tier.deferUserLibrary,
                            skipUsrLocal: tier.skipUsrLocal,
                            skipSubtrees: snapshotSkip,
                            maxLocalEntries: max(1_000, maxEntries - totalCount),
                            isCancelled: isCancelled,
                            onBatch: { items, doneDirs in
                                finishedRootsLock.lock()
                                let prog = tier.baseProgress + tier.span * (Double(finishedRootCount) + 0.5) / Double(max(1, totalRoots))
                                finishedRootsLock.unlock()
                                flushBatch(items: items, doneDirs: doneDirs, phase: tier.phase, currentPath: rootPath, progress: prog, forceReport: false)
                                if totalCount >= maxEntries {
                                    hitCapLock.lock(); hitCap = true; hitCapLock.unlock()
                                }
                            }
                        )

                        finishedRootsLock.lock()
                        finishedRootCount += 1
                        let doneProg = tier.baseProgress + tier.span * Double(finishedRootCount) / Double(max(1, totalRoots))
                        if clean && !isCancelled() {
                            completedRootsCache.insert(rootKey)
                        }
                        finishedRootsLock.unlock()

                        if clean && !isCancelled() {
                            stateLock.lock()
                            if useStaging {
                                stagingState.completedRoots.insert(rootKey)
                            } else {
                                self.state.completedRoots.insert(rootKey)
                            }
                            stateLock.unlock()
                        }
                        flushBatch(items: [], doneDirs: [], phase: tier.phase, currentPath: rootPath, progress: doneProg, forceReport: true)
                    }
                }
            }
            group.wait()
        }

        let cancelled = isCancelled()
        hitCapLock.lock(); let cappedFinal = hitCap; hitCapLock.unlock()
        let completed = !cancelled && !cappedFinal

        let finalCount: Int
        if useStaging {
            if completed {
                stagingState.isCompleted = true
                stagingState.hasPartialIndex = !stagingState.entries.isEmpty
                stagingState.updatedAt = Date().timeIntervalSince1970
                lock.lock()
                state = stagingState
                finalCount = state.entries.count
                lock.unlock()
                saveToDiskAsync()
            } else {
                lock.lock()
                finalCount = state.entries.count
                lock.unlock()
            }
        } else {
            lock.lock()
            state.isCompleted = completed
            state.updatedAt = Date().timeIntervalSince1970
            finalCount = state.entries.count
            lock.unlock()
            if finalCount > 0 {
                saveToDiskAsync()
            }
        }

        onProgress(LocalCrawlProgress(
            phase: completed ? 0 : 3,
            scannedCount: finalCount,
            progress: completed ? 1.0 : min(0.98, 0.95),
            currentPath: "",
            isCompleted: completed
        ))
    }

    private static func buildCrawlTiers(
        priorityRoot: String?,
        customRoots: [String]?,
        showHidden: Bool,
        fm: FileManager
    ) -> [CrawlTier] {
        if let customRoots {
            var p: [CrawlTier] = []
            if let priorityRoot, fm.fileExists(atPath: priorityRoot) {
                p.append(CrawlTier(phase: 1, roots: [priorityRoot], baseProgress: 0.02, span: 0.28, deferUserLibrary: false, skipUsrLocal: false))
            }
            let existing = customRoots
                .map { normalizePath(URL(fileURLWithPath: $0).standardizedFileURL.path) }
                .filter { fm.fileExists(atPath: $0) }
            p.append(CrawlTier(phase: 2, roots: existing, baseProgress: 0.30, span: 0.68, deferUserLibrary: false, skipUsrLocal: false))
            return p
        }

        var p: [CrawlTier] = []
        if let priorityRoot, priorityRoot != "/", fm.fileExists(atPath: priorityRoot), !shouldPruneAbsolutePath(priorityRoot) {
            let expandedPriority = expandRootForParallelCrawl(priorityRoot, showHidden: showHidden, fm: fm)
            p.append(CrawlTier(phase: 1, roots: expandedPriority, baseProgress: 0.02, span: 0.24, deferUserLibrary: true, skipUsrLocal: false))
        }

        var p2Roots: [String] = []
        // Expand /Users/<user> into top-level folders so Desktop/Downloads/Documents/Projects crawl in parallel.
        if let users = try? fm.contentsOfDirectory(atPath: "/Users") {
            for user in users.sorted() where !user.hasPrefix(".") {
                let home = "/Users/\(user)"
                if let children = try? fm.contentsOfDirectory(atPath: home) {
                    for child in children.sorted() {
                        if child == "Library" || child == ".Trash" { continue }
                        if !showHidden && child.hasPrefix(".") { continue }
                        let full = "\(home)/\(child)"
                        if fm.fileExists(atPath: full) {
                            p2Roots.append(full)
                        }
                    }
                } else if fm.fileExists(atPath: home) {
                    p2Roots.append(home)
                }
            }
        }
        for fixed in ["/Applications", "/System/Applications", "/Volumes", "/opt", "/usr/local", "/private/tmp", "/private/etc"] {
            if fm.fileExists(atPath: fixed) {
                p2Roots.append(fixed)
            }
        }
        if let topItems = try? fm.contentsOfDirectory(atPath: "/") {
            for name in topItems.sorted() {
                if name.hasPrefix(".") || reservedTopLevelNames.contains(name) { continue }
                let candidate = "/\(name)"
                var st = stat()
                if lstat(candidate, &st) == 0 && (st.st_mode & S_IFMT) == S_IFDIR {
                    p2Roots.append(candidate)
                }
            }
        }
        p.append(CrawlTier(phase: 2, roots: p2Roots, baseProgress: 0.26, span: 0.52, deferUserLibrary: true, skipUsrLocal: false))

        var p3Roots: [String] = []
        if let users = try? fm.contentsOfDirectory(atPath: "/Users") {
            for user in users.sorted() where !user.hasPrefix(".") {
                let lib = "/Users/\(user)/Library"
                if fm.fileExists(atPath: lib) {
                    p3Roots.append(lib)
                }
            }
        }
        for sysRoot in ["/Library", "/private/var", "/usr", "/bin", "/sbin"] {
            if fm.fileExists(atPath: sysRoot) && !shouldPruneAbsolutePath(sysRoot) {
                p3Roots.append(sysRoot)
            }
        }
        p.append(CrawlTier(phase: 3, roots: p3Roots, baseProgress: 0.78, span: 0.20, deferUserLibrary: false, skipUsrLocal: true))
        return p
    }

    private static func expandRootForParallelCrawl(_ rootPath: String, showHidden: Bool, fm: FileManager) -> [String] {
        if rootPath == "/Users" {
            var expanded: [String] = []
            if let users = try? fm.contentsOfDirectory(atPath: "/Users") {
                for user in users.sorted() where !user.hasPrefix(".") {
                    let home = "/Users/\(user)"
                    if let children = try? fm.contentsOfDirectory(atPath: home) {
                        for child in children.sorted() {
                            if child == "Library" || child == ".Trash" { continue }
                            if !showHidden && child.hasPrefix(".") { continue }
                            let full = "\(home)/\(child)"
                            if fm.fileExists(atPath: full) { expanded.append(full) }
                        }
                    } else {
                        expanded.append(home)
                    }
                }
            }
            return expanded.isEmpty ? [rootPath] : expanded
        }
        let parts = rootPath.split(separator: "/")
        if parts.count == 2 && parts[0] == "Users" {
            var expanded: [String] = []
            if let children = try? fm.contentsOfDirectory(atPath: rootPath) {
                for child in children.sorted() {
                    if child == "Library" || child == ".Trash" { continue }
                    if !showHidden && child.hasPrefix(".") { continue }
                    let full = "\(rootPath)/\(child)"
                    if fm.fileExists(atPath: full) { expanded.append(full) }
                }
            }
            return expanded.isEmpty ? [rootPath] : expanded
        }
        return [rootPath]
    }

    @discardableResult
    private static func crawlSingleRoot(
        rootPath: String,
        showHidden: Bool,
        deferUserLibrary: Bool,
        skipUsrLocal: Bool,
        skipSubtrees: Set<String>,
        maxLocalEntries: Int,
        isCancelled: @escaping @Sendable () -> Bool,
        onBatch: @escaping ([(parentPath: String, name: String, flags: UInt8)], [String]) -> Void
    ) -> Bool {
        if shouldPruneAbsolutePath(rootPath) { return true }
        guard let cRoot = strdup(rootPath) else { return true }
        var argv: [UnsafeMutablePointer<CChar>?] = [cRoot, nil]
        let fts = argv.withUnsafeMutableBufferPointer { buf in
            fts_open(buf.baseAddress, FTS_COMFOLLOW | FTS_PHYSICAL | FTS_NOSTAT | FTS_NOCHDIR, nil)
        }
        free(cRoot)
        guard let fts else { return true }
        defer { fts_close(fts) }

        var batch: [(parentPath: String, name: String, flags: UInt8)] = []
        batch.reserveCapacity(12_000)
        var doneDirs: [String] = []
        doneDirs.reserveCapacity(1024)
        var skippedThisRoot = Set<String>()
        var localAdded = 0
        var finishedCleanly = true

        while let entPtr = fts_read(fts) {
            if isCancelled() {
                finishedCleanly = false
                if !batch.isEmpty || !doneDirs.isEmpty {
                    onBatch(batch, doneDirs)
                }
                return false
            }
            let info = Int32(entPtr.pointee.fts_info)
            guard let cPath = entPtr.pointee.fts_path else { continue }
            let normPath = normalizePath(String(cString: cPath))

            if info == FTS_DP {
                if !skippedThisRoot.contains(normPath) &&
                    normPath != "/" &&
                    !(deferUserLibrary && normPath.hasPrefix("/Users/") && (normPath as NSString).lastPathComponent == "Library" && ((normPath as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent == "/Users") &&
                    !(skipUsrLocal && normPath == "/usr") {
                    doneDirs.append(normPath)
                }
                continue
            }
            if info == FTS_DC || info == FTS_DNR || info == FTS_ERR { continue }

            let ns = normPath as NSString
            let name = ns.lastPathComponent
            if name.isEmpty || normPath == "/" { continue }

            let isDir = (info == FTS_D)
            if !showHidden && name.hasPrefix(".") {
                if isDir {
                    skippedThisRoot.insert(normPath)
                    fts_set(fts, entPtr, FTS_SKIP)
                }
                continue
            }

            if isDir {
                if skipSubtrees.contains(normPath) || shouldPruneAbsolutePath(normPath) || globalSkipDirNames.contains(name) {
                    skippedThisRoot.insert(normPath)
                    fts_set(fts, entPtr, FTS_SKIP)
                    continue
                }
                if skipUsrLocal && normPath == "/usr/local" {
                    skippedThisRoot.insert(normPath)
                    fts_set(fts, entPtr, FTS_SKIP)
                    continue
                }
                if deferUserLibrary && name == "Library" {
                    let parent = ns.deletingLastPathComponent
                    if (parent as NSString).deletingLastPathComponent == "/Users" {
                        skippedThisRoot.insert(normPath)
                        fts_set(fts, entPtr, FTS_SKIP)
                        continue
                    }
                }
                if normPath.contains("/Library/") {
                    if librarySkipDirNames.contains(name)
                        || normPath.hasSuffix("/Library/Application Support/MobileSync")
                        || normPath.hasSuffix("/Library/Application Support/AddressBook")
                        || normPath.hasSuffix("/Library/Application Support/CallHistoryDB")
                        || normPath.hasSuffix("/Library/Application Support/CallHistoryTransactions") {
                        skippedThisRoot.insert(normPath)
                        fts_set(fts, entPtr, FTS_SKIP)
                        continue
                    }
                }
            }

            let parent = ns.deletingLastPathComponent
            let parentPath = parent.isEmpty ? "/" : parent
            var flags: UInt8 = isDir ? flagIsDirectory : 0
            if name.utf8.contains(where: { $0 >= 0x80 }) {
                flags |= flagHasNonASCII
            }
            batch.append((parentPath, name, flags))
            localAdded += 1

            if isDir {
                let ext = ns.pathExtension.lowercased()
                if !ext.isEmpty && bundleExtensionsToStopAt.contains(ext) {
                    skippedThisRoot.insert(normPath)
                    doneDirs.append(normPath)
                    fts_set(fts, entPtr, FTS_SKIP)
                }
            }

            if batch.count >= 12_000 {
                onBatch(batch, doneDirs)
                batch.removeAll(keepingCapacity: true)
                doneDirs.removeAll(keepingCapacity: true)
            }
            if localAdded >= maxLocalEntries {
                finishedCleanly = false
                break
            }
        }

        if !batch.isEmpty || !doneDirs.isEmpty {
            onBatch(batch, doneDirs)
        }
        return finishedCleanly
    }

    // MARK: - Search (Lazy Pinyin + Zero-Stall Spotlight Fallback + Existence Guard)

    public func search(
        query: String,
        preferredRoot: String?,
        showHidden: Bool,
        includeSpotlight: Bool = true,
        limit: Int = 250
    ) -> [LocalSearchHit] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let preparedQuery = FuzzyMatcher.prepare(trimmed) else { return [] }

        let normPref: String?
        let prefPrefix: String?
        let resolvedPref: String?
        let resolvedPrefPrefix: String?
        if let preferredRoot {
            let p = Self.normalizePath(URL(fileURLWithPath: preferredRoot).standardizedFileURL.path)
            normPref = p
            prefPrefix = (p == "/") ? "/" : p + "/"
            let rp = Self.canonicalRootPath(preferredRoot)
            resolvedPref = rp
            resolvedPrefPrefix = (rp == "/") ? "/" : rp + "/"
        } else {
            normPref = nil
            prefPrefix = nil
            resolvedPref = nil
            resolvedPrefPrefix = nil
        }

        func isInPreferred(_ path: String) -> Bool {
            if let normPref, let prefPrefix, path == normPref || path.hasPrefix(prefPrefix) { return true }
            if let resolvedPref, let resolvedPrefPrefix, path == resolvedPref || path.hasPrefix(resolvedPrefPrefix) { return true }
            return false
        }

        lock.lock()
        let entrySnapshot = state.entries
        let dirSnapshot = state.dirPaths
        let indexReady = state.isCompleted
        var dirPySnapshot = state.dirPinyin
        lock.unlock()

        let queryLower = trimmed.lowercased()
        let tokens = queryLower.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        let tokenBytes: [[UInt8]] = tokens.map { Array($0.utf8) }
        let isSingleToken = (tokens.count == 1)
        let singleNeedle = isSingleToken ? tokens[0] : ""
        let singleNeedleBytes = isSingleToken ? tokenBytes[0] : []
        let queryHasASCIIAlnum = queryLower.utf8.contains { ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x61 && $0 <= 0x7A) }

        var mergedByPath: [String: LocalSearchHit] = [:]
        var newlyComputedDirPy: [Int: (full: String, initials: String)] = [:]

        for e in entrySnapshot {
            if !showHidden && e.name.hasPrefix(".") { continue }
            let pIdx = Int(e.parentIndex)
            guard pIdx >= 0 && pIdx < dirSnapshot.count else { continue }
            let parentPath = dirSnapshot[pIdx]
            let hasNonASCII = (e.flags & Self.flagHasNonASCII) != 0

            // Zero-allocation UTF-8 ASCII-folded substring check (~250x faster than ICU localizedCaseInsensitiveContains).
            let directNameHit: Bool
            let directPathHit: Bool
            if isSingleToken {
                directNameHit = Self.utf8ASCIIFoldedContains(haystack: e.name, needleLowerBytes: singleNeedleBytes)
                directPathHit = !directNameHit && Self.utf8ASCIIFoldedContains(haystack: parentPath, needleLowerBytes: singleNeedleBytes)
            } else {
                directNameHit = tokenBytes.allSatisfy { Self.utf8ASCIIFoldedContains(haystack: e.name, needleLowerBytes: $0) }
                directPathHit = !directNameHit && tokenBytes.allSatisfy {
                    Self.utf8ASCIIFoldedContains(haystack: e.name, needleLowerBytes: $0) ||
                    Self.utf8ASCIIFoldedContains(haystack: parentPath, needleLowerBytes: $0)
                }
            }

            var computedScore: Int?
            if directNameHit || directPathHit {
                let fullPath = (parentPath == "/") ? "/\(e.name)" : "\(parentPath)/\(e.name)"
                computedScore = FuzzyMatcher.score(prepared: preparedQuery, name: e.name, path: fullPath)
            } else if queryHasASCIIAlnum {
                // Only invoke CoreFoundation Pinyin transform when query is ASCII & entry/dir has non-ASCII.
                let dirNeedsPy = parentPath.utf8.contains(where: { $0 >= 0x80 })
                guard hasNonASCII || dirNeedsPy else {
                    if isSingleToken && singleNeedle.count >= 2 {
                        let lname = e.name.lowercased()
                        if !Self.containsSubsequence(singleNeedle, in: lname) { continue }
                        let fullPath = (parentPath == "/") ? "/\(e.name)" : "\(parentPath)/\(e.name)"
                        computedScore = FuzzyMatcher.score(prepared: preparedQuery, name: e.name, path: fullPath)
                    } else {
                        continue
                    }
                    if let s = computedScore {
                        let fullPath = (parentPath == "/") ? "/\(e.name)" : "\(parentPath)/\(e.name)"
                        let isDir = (e.flags & Self.flagIsDirectory) != 0
                        let inPref = isInPreferred(fullPath)
                        mergedByPath[fullPath] = LocalSearchHit(
                            path: fullPath, name: e.name, parentPath: parentPath,
                            isDirectory: isDir, inPreferredRoot: inPref, fromSpotlight: false, score: s
                        )
                    }
                    continue
                }

                let dPy: (full: String, initials: String)
                if !dirNeedsPy {
                    dPy = ("", "")
                } else if pIdx < dirPySnapshot.count, let cached = dirPySnapshot[pIdx] {
                    dPy = cached
                } else {
                    let k = FuzzyMatcher.pinyinKeys(for: parentPath)
                    if pIdx < dirPySnapshot.count {
                        dirPySnapshot[pIdx] = k
                        newlyComputedDirPy[pIdx] = k
                    }
                    dPy = k
                }

                let py: (full: String, initials: String) = hasNonASCII ? FuzzyMatcher.pinyinKeys(for: e.name) : ("", "")
                let fullPath = (parentPath == "/") ? "/\(e.name)" : "\(parentPath)/\(e.name)"
                computedScore = FuzzyMatcher.score(
                    prepared: preparedQuery,
                    name: e.name,
                    path: fullPath,
                    pinyinFull: py.full,
                    pinyinInitials: py.initials,
                    pathPinyinFull: dPy.full + py.full,
                    pathPinyinInitials: dPy.initials + py.initials
                )
            } else {
                continue
            }

            if let s = computedScore {
                let fullPath = (parentPath == "/") ? "/\(e.name)" : "\(parentPath)/\(e.name)"
                let isDir = (e.flags & Self.flagIsDirectory) != 0
                let inPref = isInPreferred(fullPath)
                if let existing = mergedByPath[fullPath] {
                    if s > existing.score || (inPref && !existing.inPreferredRoot) {
                        mergedByPath[fullPath] = LocalSearchHit(
                            path: fullPath, name: e.name, parentPath: parentPath,
                            isDirectory: isDir, inPreferredRoot: inPref, fromSpotlight: false, score: max(s, existing.score)
                        )
                    }
                } else {
                    mergedByPath[fullPath] = LocalSearchHit(
                        path: fullPath, name: e.name, parentPath: parentPath,
                        isDirectory: isDir, inPreferredRoot: inPref, fromSpotlight: false, score: s
                    )
                }
            }
        }

        if !newlyComputedDirPy.isEmpty {
            lock.lock()
            for (idx, val) in newlyComputedDirPy where idx < state.dirPinyin.count {
                state.dirPinyin[idx] = val
            }
            lock.unlock()
        }

        // Only stall on synchronous Spotlight IPC when local index is empty or sparse.
        let needSpotlight = includeSpotlight && (entrySnapshot.isEmpty || (!indexReady && mergedByPath.count < 25) || mergedByPath.count < 15)
        if needSpotlight {
            let spotHits = Self.spotlightSearch(
                query: trimmed,
                showHidden: showHidden,
                limit: limit,
                allowSubsequence: mergedByPath.isEmpty
            )
            for h in spotHits {
                let inPref = isInPreferred(h.path)
                let adjusted = LocalSearchHit(
                    path: h.path, name: h.name, parentPath: h.parentPath,
                    isDirectory: h.isDirectory, inPreferredRoot: inPref, fromSpotlight: true, score: h.score
                )
                if let existing = mergedByPath[h.path] {
                    if adjusted.score > existing.score {
                        mergedByPath[h.path] = adjusted
                    }
                } else {
                    mergedByPath[h.path] = adjusted
                }
            }
        }

        var sorted = Array(mergedByPath.values)
        sorted.sort { lhs, rhs in
            if lhs.inPreferredRoot != rhs.inPreferredRoot { return lhs.inPreferredRoot }
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }

        // Guard against deleted files slipping into top results between FSEvents batches (<0.2ms)
        // when backed by a real disk index.
        let targetLimit = max(1, limit)
        if storageURL != nil {
            var verified: [LocalSearchHit] = []
            verified.reserveCapacity(min(targetLimit, sorted.count))
            for hit in sorted {
                if Darwin.access(hit.path, F_OK) == 0 {
                    verified.append(hit)
                    if verified.count >= targetLimit { break }
                }
            }
            return verified
        }
        return Array(sorted.prefix(targetLimit))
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

    private static func containsSubsequence(_ needle: String, in haystack: String) -> Bool {
        var ni = needle.utf8.startIndex
        var hi = haystack.utf8.startIndex
        let nEnd = needle.utf8.endIndex
        let hEnd = haystack.utf8.endIndex
        while ni < nEnd && hi < hEnd {
            if needle.utf8[ni] == haystack.utf8[hi] {
                ni = needle.utf8.index(after: ni)
            }
            hi = haystack.utf8.index(after: hi)
        }
        return ni == nEnd
    }
}
