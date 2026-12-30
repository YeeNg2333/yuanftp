import Foundation
import UniformTypeIdentifiers
import YuanFTPCore

struct LocalDragEnvelope: Codable, Sendable {
    let kind: String
    let paths: [String]

    init(paths: [String]) {
        self.kind = DragPayloadHelper.localKind
        self.paths = paths
    }
}

struct RemoteDragItem: Codable, Sendable {
    let name: String
    let rawNameBytes: Data
    let path: String
    let isDirectory: Bool
    let size: Int64
    let modifiedAt: Date?
    let permissions: String?

    init(from item: RemoteItem) {
        self.name = item.name
        self.rawNameBytes = item.rawNameBytes
        self.path = item.path
        self.isDirectory = item.isDirectory
        self.size = item.size
        self.modifiedAt = item.modifiedAt
        self.permissions = item.permissions
    }

    func toRemoteItem() -> RemoteItem {
        RemoteItem(
            name: name,
            rawNameBytes: rawNameBytes,
            path: path,
            isDirectory: isDirectory,
            size: size,
            modifiedAt: modifiedAt,
            permissions: permissions
        )
    }
}

struct RemoteDragEnvelope: Codable, Sendable {
    let kind: String
    let sourceWindowID: UUID
    let sourceRemotePaneID: UUID?
    let items: [RemoteDragItem]

    init(sourceWindowID: UUID, sourceRemotePaneID: UUID? = nil, items: [RemoteItem]) {
        self.kind = DragPayloadHelper.remoteKind
        self.sourceWindowID = sourceWindowID
        self.sourceRemotePaneID = sourceRemotePaneID
        self.items = items.map(RemoteDragItem.init(from:))
    }
}

struct RemoteDropSourceKey: Hashable, Sendable {
    let windowID: UUID
    let paneID: UUID?
}

enum DragPayloadHelper {
    static let localKind = "yuanftp.local"
    static let remoteKind = "yuanftp.remote"

    /// Custom `.item`-conforming UTTypes that do NOT conform to `public.data` or `public.json`,
    /// so Finder never materializes internal drag metadata as `JSON.json`.
    static let localDragUTI: UTType = UTType(filenameExtension: "yuanftplocal", conformingTo: .item)!
    static let remoteDragUTI: UTType = UTType(filenameExtension: "yuanftpremote", conformingTo: .item)!

    /// Picks the exact UTI and `suggestedName` for `NSItemProvider.registerFileRepresentation`
    /// so macOS `FilePromiseProvider` preserves the original filename & extension without doubling it
    /// (e.g. avoids `实验报告.docx.docx`) and preserves non-preferred extensions (`photo.jpg`, `index.htm`).
    static func resolvePromiseTypeAndSuggestedName(fileName: String, isDirectory: Bool) -> (typeID: String, suggestedName: String) {
        if isDirectory {
            return (UTType.folder.identifier, fileName)
        }
        let ext = (fileName as NSString).pathExtension
        if !ext.isEmpty,
           let ut = UTType(filenameExtension: ext),
           !ut.isDynamic,
           let prefExt = ut.preferredFilenameExtension,
           prefExt.caseInsensitiveCompare(ext) == .orderedSame {
            return (ut.identifier, (fileName as NSString).deletingPathExtension)
        }
        return (UTType.data.identifier, fileName)
    }

    static func makeLocalItemProvider(primaryURL: URL, allURLs: [URL]) -> NSItemProvider {
        let provider = NSItemProvider()
        // Register the real file URL FIRST so dragging out to Finder copies/moves the actual file.
        provider.registerObject(primaryURL as NSURL, visibility: .all)
        let envelope = LocalDragEnvelope(paths: allURLs.map(\.path))
        if let data = try? JSONEncoder().encode(envelope) {
            provider.registerDataRepresentation(
                forTypeIdentifier: localDragUTI.identifier,
                visibility: .ownProcess
            ) { completion in
                completion(data, nil)
                return nil
            }
        }
        return provider
    }

    static func makeRemoteItemProvider(
        windowID: UUID,
        remotePaneID: UUID,
        primaryItem: RemoteItem,
        allItems: [RemoteItem]
    ) -> NSItemProvider {
        let provider = NSItemProvider()
        let info = resolvePromiseTypeAndSuggestedName(fileName: primaryItem.name, isDirectory: primaryItem.isDirectory)
        provider.suggestedName = info.suggestedName

        // Register real file/folder promise FIRST so dragging to Finder downloads the actual file/folder.
        provider.registerFileRepresentation(
            forTypeIdentifier: info.typeID,
            fileOptions: [],
            visibility: .all
        ) { completion in
            let progress = Progress(totalUnitCount: max(1, primaryItem.size > 0 ? primaryItem.size : 100))
            Task { @MainActor in
                guard let vm = WorkspaceRegistry.shared.viewModel(for: windowID),
                      let session = vm.remotePane(id: remotePaneID) ?? (vm.activeRemotePane.isConnected ? vm.activeRemotePane : nil),
                      session.isConnected else {
                    DispatchQueue.global(qos: .userInitiated).async {
                        completion(nil, false, YuanFTPError.connectionFailed("未连接服务器"))
                    }
                    return
                }
                await session.fulfillFinderPromiseDownload(
                    item: primaryItem,
                    progress: progress,
                    completion: completion
                )
            }
            return progress
        }

        // Register internal multi-select metadata SECOND under non-data `.item` UTI for in-app drops.
        let envelope = RemoteDragEnvelope(sourceWindowID: windowID, sourceRemotePaneID: remotePaneID, items: allItems)
        if let data = try? JSONEncoder().encode(envelope) {
            provider.registerDataRepresentation(
                forTypeIdentifier: remoteDragUTI.identifier,
                visibility: .ownProcess
            ) { completion in
                completion(data, nil)
                return nil
            }
        }
        return provider
    }

    /// Loads local file URLs dragged either from YuanFTP's local panes (multi-select aware)
    /// or externally from Finder. Explicitly ignores remote-to-remote drags (`yuanftp.remote`).
    static func loadLocalDropURLs(
        from providers: [NSItemProvider],
        completion: @escaping @MainActor ([URL]) -> Void
    ) {
        let localType = localDragUTI.identifier
        let fileURLType = UTType.fileURL.identifier

        let internalProviders = providers.filter { $0.hasItemConformingToTypeIdentifier(localType) }
        if !internalProviders.isEmpty {
            let group = DispatchGroup()
            let box = LockedURLBox()
            for provider in internalProviders {
                group.enter()
                provider.loadDataRepresentation(forTypeIdentifier: localType) { data, _ in
                    defer { group.leave() }
                    guard let data,
                          let env = try? JSONDecoder().decode(LocalDragEnvelope.self, from: data),
                          env.kind == localKind else { return }
                    let urls = env.paths.map { URL(fileURLWithPath: $0) }
                    box.append(contentsOf: urls)
                }
            }
            group.notify(queue: .main) {
                let unique = deduplicateURLs(box.drain())
                if !unique.isEmpty {
                    Task { @MainActor in completion(unique) }
                }
            }
            return
        }

        let urlProviders = providers.filter { $0.hasItemConformingToTypeIdentifier(fileURLType) }
        guard !urlProviders.isEmpty else { return }
        let group = DispatchGroup()
        let box = LockedURLBox()
        for provider in urlProviders {
            group.enter()
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                defer { group.leave() }
                if let url {
                    box.append(url)
                }
            }
        }
        group.notify(queue: .main) {
            let unique = deduplicateURLs(box.drain())
            if !unique.isEmpty {
                Task { @MainActor in completion(unique) }
            }
        }
    }

    /// Loads remote items dragged from any YuanFTP remote pane or inline global search pane.
    static func loadRemoteDrop(
        from providers: [NSItemProvider],
        completion: @escaping @MainActor (UUID, UUID?, [RemoteItem]) -> Void
    ) {
        let remoteType = remoteDragUTI.identifier
        let internalProviders = providers.filter { $0.hasItemConformingToTypeIdentifier(remoteType) }
        guard !internalProviders.isEmpty else { return }

        let group = DispatchGroup()
        let box = LockedRemoteBox()
        for provider in internalProviders {
            group.enter()
            provider.loadDataRepresentation(forTypeIdentifier: remoteType) { data, _ in
                defer { group.leave() }
                guard let data,
                      let env = try? JSONDecoder().decode(RemoteDragEnvelope.self, from: data),
                      env.kind == remoteKind,
                      !env.items.isEmpty else { return }
                box.append(
                    key: RemoteDropSourceKey(windowID: env.sourceWindowID, paneID: env.sourceRemotePaneID),
                    items: env.items.map { $0.toRemoteItem() }
                )
            }
        }
        group.notify(queue: .main) {
            let collected = box.drain()
            for (source, items) in collected {
                var seen = Set<String>()
                let dedup = items.filter { seen.insert($0.id).inserted }
                if !dedup.isEmpty {
                    Task { @MainActor in completion(source.windowID, source.paneID, dedup) }
                }
            }
        }
    }

    private static func deduplicateURLs(_ urls: [URL]) -> [URL] {
        var seen = Set<String>()
        return urls.filter { seen.insert($0.standardizedFileURL.path).inserted }
    }
}

private final class LockedURLBox: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [URL] = []

    func append(_ url: URL) {
        lock.lock()
        storage.append(url)
        lock.unlock()
    }

    func append(contentsOf urls: [URL]) {
        lock.lock()
        storage.append(contentsOf: urls)
        lock.unlock()
    }

    func drain() -> [URL] {
        lock.lock()
        defer { lock.unlock() }
        let out = storage
        storage.removeAll()
        return out
    }
}

private final class LockedRemoteBox: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [RemoteDropSourceKey: [RemoteItem]] = [:]

    func append(key: RemoteDropSourceKey, items: [RemoteItem]) {
        lock.lock()
        storage[key, default: []].append(contentsOf: items)
        lock.unlock()
    }

    func drain() -> [RemoteDropSourceKey: [RemoteItem]] {
        lock.lock()
        defer { lock.unlock() }
        let out = storage
        storage.removeAll()
        return out
    }
}

/// Tracks open workspace windows weakly so remote-to-local drag-and-drop works seamlessly even across windows.
@MainActor
final class WorkspaceRegistry {
    static let shared = WorkspaceRegistry()

    private final class WeakBox {
        weak var vm: WorkspaceViewModel?
        init(_ vm: WorkspaceViewModel) { self.vm = vm }
    }

    private var entries: [UUID: WeakBox] = [:]

    func register(_ vm: WorkspaceViewModel) {
        prune()
        entries[vm.windowID] = WeakBox(vm)
    }

    func unregister(_ windowID: UUID) {
        entries.removeValue(forKey: windowID)
        prune()
    }

    func viewModel(for windowID: UUID) -> WorkspaceViewModel? {
        prune()
        return entries[windowID]?.vm
    }

    var activeWindowCount: Int {
        prune()
        return entries.count
    }

    var primaryViewModel: WorkspaceViewModel? {
        prune()
        return entries.values.compactMap(\.vm).first
    }

    var localIndexBuildingSnapshot: (scanned: Int, progress: Double)? {
        prune()
        for box in entries.values {
            if let vm = box.vm, vm.isBuildingLocalIndex {
                return (vm.globalLocalSearchScannedCount, vm.globalLocalSearchProgress)
            }
        }
        return nil
    }

    func triggerLocalIndexRebuild(forceClear: Bool) {
        if let vm = primaryViewModel {
            if forceClear {
                vm.rebuildLocalSearchIndex()
            } else {
                vm.resumeLocalSearchIndex()
            }
        }
    }

    func stopLocalIndexBuild() {
        prune()
        for box in entries.values {
            if let vm = box.vm, vm.isBuildingLocalIndex {
                vm.stopLocalIndexing()
            }
        }
    }

    func clearLocalIndexCache() {
        prune()
        if let vm = primaryViewModel {
            vm.clearLocalSearchIndexCache()
        } else {
            LocalSearchIndexStore.shared.clear(removeDiskCache: true)
        }
    }

    private func prune() {
        entries = entries.filter { $0.value.vm != nil }
    }
}
