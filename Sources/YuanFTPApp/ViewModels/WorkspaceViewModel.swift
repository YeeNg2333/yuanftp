import Foundation
import SwiftUI
import AppKit
import Combine
import YuanFTPCore

enum WorkspaceSide {
    case local
    case remote
}

struct LocalFileItem: Identifiable, Hashable {
    var id: String { url.path }
    let url: URL
    let name: String
    let isDirectory: Bool
    let size: Int64
    var calculatedSize: Int64?
    var isCalculatingSize: Bool
    let modifiedAt: Date?
    let relativePath: String?
    let isInCurrentFolder: Bool

    init(
        url: URL,
        name: String,
        isDirectory: Bool,
        size: Int64,
        calculatedSize: Int64? = nil,
        isCalculatingSize: Bool = false,
        modifiedAt: Date?,
        relativePath: String? = nil,
        isInCurrentFolder: Bool = false
    ) {
        self.url = url
        self.name = name
        self.isDirectory = isDirectory
        self.size = size
        self.calculatedSize = calculatedSize
        self.isCalculatingSize = isCalculatingSize
        self.modifiedAt = modifiedAt
        self.relativePath = relativePath
        self.isInCurrentFolder = isInCurrentFolder
    }

    var sortableSize: Int64 {
        isDirectory ? (calculatedSize ?? -1) : size
    }

    var formattedSize: String {
        if isDirectory {
            if let s = calculatedSize {
                return ByteSizeFormatter.format(s)
            }
            return isCalculatingSize ? "..." : "--"
        }
        return ByteSizeFormatter.format(size)
    }

    var sortableModifiedTime: TimeInterval {
        modifiedAt?.timeIntervalSince1970 ?? -1
    }
}

extension Notification.Name {
    static let yuanFTPProfilesDidChange = Notification.Name("com.yuanftp.profilesDidChange")
}

struct LocalPaneState: Identifiable, Hashable {
    let id: UUID
    var directoryURL: URL
    var pathInput: String
    var searchQuery: String {
        didSet { rebuildDisplayedItems() }
    }
    var items: [LocalFileItem] {
        didSet { rebuildDisplayedItems() }
    }
    var selectedIDs: Set<String>
    var sortField: FileSortField {
        didSet { rebuildDisplayedItems() }
    }
    var sortAscending: Bool {
        didSet { rebuildDisplayedItems() }
    }
    var backHistory: [URL] = []
    var forwardHistory: [URL] = []
    var canGoBack: Bool { !backHistory.isEmpty }
    var canGoForward: Bool { !forwardHistory.isEmpty }
    private(set) var displayedItems: [LocalFileItem] = []

    init(
        id: UUID = UUID(),
        directoryURL: URL,
        searchQuery: String = "",
        items: [LocalFileItem] = [],
        selectedIDs: Set<String> = [],
        sortField: FileSortField = .defaultOrder,
        sortAscending: Bool = true
    ) {
        self.id = id
        self.directoryURL = directoryURL
        self.pathInput = directoryURL.path
        self.searchQuery = searchQuery
        self.items = items
        self.selectedIDs = selectedIDs
        self.sortField = sortField
        self.sortAscending = sortAscending
        rebuildDisplayedItems()
    }

    static func == (lhs: LocalPaneState, rhs: LocalPaneState) -> Bool {
        lhs.id == rhs.id &&
        lhs.directoryURL == rhs.directoryURL &&
        lhs.pathInput == rhs.pathInput &&
        lhs.searchQuery == rhs.searchQuery &&
        lhs.items == rhs.items &&
        lhs.selectedIDs == rhs.selectedIDs &&
        lhs.sortField == rhs.sortField &&
        lhs.sortAscending == rhs.sortAscending
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
        hasher.combine(directoryURL)
        hasher.combine(pathInput)
        hasher.combine(searchQuery)
        hasher.combine(items)
        hasher.combine(selectedIDs)
        hasher.combine(sortField)
        hasher.combine(sortAscending)
    }

    private mutating func rebuildDisplayedItems() {
        let sorted = sortedItems
        guard let prepared = FuzzyMatcher.prepare(searchQuery) else {
            displayedItems = sorted
            return
        }
        var scored: [(item: LocalFileItem, score: Int)] = []
        for item in sorted {
            let py = FuzzyMatcher.pinyinKeys(for: item.name)
            if let s = FuzzyMatcher.score(
                prepared: prepared,
                name: item.name,
                path: item.url.path,
                pinyinFull: py.full,
                pinyinInitials: py.initials
            ) {
                scored.append((item, s))
            }
        }
        scored.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return lhs.item.name.localizedStandardCompare(rhs.item.name) == .orderedAscending
        }
        displayedItems = scored.map(\.item)
    }

    var sortedItems: [LocalFileItem] {
        items.sorted { lhs, rhs in
            switch sortField {
            case .defaultOrder:
                if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            case .name:
                let cmp = lhs.name.localizedStandardCompare(rhs.name)
                if cmp == .orderedSame { return lhs.id < rhs.id }
                return sortAscending ? (cmp == .orderedAscending) : (cmp == .orderedDescending)
            case .size:
                if lhs.sortableSize != rhs.sortableSize {
                    return sortAscending ? (lhs.sortableSize < rhs.sortableSize) : (lhs.sortableSize > rhs.sortableSize)
                }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            case .modified:
                if lhs.sortableModifiedTime != rhs.sortableModifiedTime {
                    return sortAscending ? (lhs.sortableModifiedTime < rhs.sortableModifiedTime) : (lhs.sortableModifiedTime > rhs.sortableModifiedTime)
                }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
        }
    }
}

struct PendingDownloadPrompt: Identifiable {
    let id = UUID()
    let sourceRemotePaneID: UUID
    let items: [RemoteItem]
    let openWhenDone: Bool
    let useMultiEndpoint: Bool
}

struct PreviewEditContext: Identifiable {
    let id = UUID()
    let sourceRemotePaneID: UUID
    let remoteItem: RemoteItem
    let localTempURL: URL
    let initialText: String
    let originalEncoding: RemoteEncodingOption
    let isTextEditable: Bool
}

@MainActor
final class WorkspaceViewModel: ObservableObject {
    let windowID = UUID()

    // Shared Stores (accessible to RemotePaneSession)
    internal let profileStore = ProfileStore()
    internal let vault = CredentialVault()
    internal let snapshotStore = DirectorySnapshotStore()
    internal let subscriptionStore = FolderSubscriptionStore()
    internal let remoteIndexStore = RemoteSearchIndexStore()
    internal let localFolderSizeStore = LocalFolderSizeStore()
    internal let historyStore = TransferHistoryStore()
    internal let settings = AppSettings.shared

    // Profiles & Storage
    @Published var profiles: [ConnectionProfile] = []
    @Published var selectedProfileID: UUID?

    // Remote Multi-Pane Sessions (1–4 side-by-side in right column)
    @Published var remotePanes: [RemotePaneSession] = []
    @Published var activeRemotePaneID: UUID = UUID()
    private var remotePaneCancellables: [UUID: AnyCancellable] = [:]

    // Inline Side-by-Side Global Search Sub-Panes
    @Published var showRemoteGlobalSearch: Bool = false
    @Published var globalRemoteTargetPaneID: UUID?
    @Published var showLocalGlobalSearch: Bool = false

    // Local Global Search (Whole-Mac Spotlight + Tiered Background Index)
    @Published var globalLocalSearchQuery: String = ""
    @Published var globalLocalTargetPaneID: UUID?
    @Published var globalLocalSearchResults: [LocalFileItem] = []
    @Published var isSearchingGlobalLocal: Bool = false
    @Published var isBuildingLocalIndex: Bool = false
    @Published var localIndexPhase: Int = 0
    @Published var localIndexCurrentPath: String = ""
    @Published var globalLocalSearchProgress: Double = 0.0
    @Published var globalLocalSearchScannedCount: Int = 0
    @Published var globalLocalSearchCompleted: Bool = false
    @Published var localIndexPaused: Bool = false

    // Local Multi-Pane Browser (1–4 persistent folders)
    @Published var localPanes: [LocalPaneState] = []
    @Published var activeLocalPaneID: UUID = UUID()
    @Published var focusedSide: WorkspaceSide = .local
    @Published var pendingDownloadPrompt: PendingDownloadPrompt?

    // Transfers & Logs (shared across all remote panes in this window)
    @Published var transfers: [TransferTask] = []
    @Published var logs: [LogEntry] = []
    @Published var rawCommandText: String = ""
    @Published var showBottomDrawer = false
    @Published var activeDrawerTab: Int = 0 // 0 = Transfers, 1 = Console

    // Sheets & Alerts
    @Published var showConnectionSheet = false
    @Published var editingProfile: ConnectionProfile = ConnectionProfile()
    @Published var editingProfileSecret: String = ""
    @Published var showNewFolderAlert = false
    @Published var newFolderName = ""
    @Published var newFolderRemotePaneID: UUID?
    @Published var showNewLocalFolderAlert = false
    @Published var newLocalFolderName = ""
    @Published var newLocalFolderPaneID: UUID?
    @Published var showRenameAlert = false
    @Published var renameItemTarget: RemoteItem?
    @Published var renameRemotePaneID: UUID?
    @Published var renameText = ""
    @Published var showDeleteConfirmAlert = false
    @Published var pendingDeleteItems: [RemoteItem] = []
    @Published var pendingDeleteRemotePaneID: UUID?
    @Published var subfolderSheetRemotePaneID: UUID?
    @Published var showSubfolderSheet = false
    @Published var subscriptionRevision: Int = 0
    @Published var subscriptionSheetRemotePaneID: UUID?
    @Published var showSubscriptionSheet = false
    @Published var globalSubscriptionResultsByServer: [String: [SubscribedFolderCheckResult]] = [:]
    @Published var isCheckingAllSubscriptions: Bool = false
    @Published var activeUserGuideTab: UserGuideTab?
    @Published var previewContext: PreviewEditContext?
    @Published var showSettingsSheet = false
    @Published var toastMessage: String?

    private var logSaveWorkItem: Task<Void, Never>?
    private var logFlushTask: Task<Void, Never>?
    private var pendingLogs: [LogEntry] = []
    private var localRefreshCoalesceTask: Task<Void, Never>?

    internal let localSearchIndexStore = LocalSearchIndexStore.shared
    private var localFSMonitor: LocalFileSystemMonitor?
    private var paneDirWatchers: [UUID: DispatchSourceFileSystemObject] = [:]
    private var paneDirWatchFDs: [UUID: Int32] = [:]
    private var localIndexCancelFlag = CancelFlag()
    private var localIndexTask: Task<Void, Never>?
    private var latestLocalCrawlProgress: LocalCrawlProgress?
    private var userStoppedLocalIndex = false
    private var localSizeTasks: [UUID: Task<Void, Never>] = [:]
    private var autoIndexSettingCancellable: AnyCancellable?
    private var localAutoIndexSettingCancellable: AnyCancellable?
    private var indexConcurrencySettingCancellable: AnyCancellable?
    private var globalLocalSearchTask: Task<Void, Never>?
    private var profilesObserver: NSObjectProtocol?
    private var launchSubscriptionTask: Task<Void, Never>?
    private static var didRunLaunchSubscriptionCheck = false

    // MARK: - Active Remote Pane Convenience Accessors

    var activeRemotePane: RemotePaneSession {
        if let found = remotePanes.first(where: { $0.id == activeRemotePaneID }) {
            return found
        }
        return remotePanes[0]
    }

    func remotePane(id: UUID?) -> RemotePaneSession? {
        guard let id else { return nil }
        return remotePanes.first(where: { $0.id == id })
    }

    var subfolderSheetRemotePane: RemotePaneSession {
        remotePane(id: subfolderSheetRemotePaneID) ?? activeRemotePane
    }

    var subscriptionSheetRemotePane: RemotePaneSession {
        remotePane(id: subscriptionSheetRemotePaneID) ?? activeRemotePane
    }

    func openSubscriptionSheet(paneID: UUID? = nil) {
        subscriptionSheetRemotePaneID = paneID ?? activeRemotePaneID
        showSubscriptionSheet = true
    }

    var hasAnyUnreadSubscriptionAlerts: Bool {
        if remotePanes.contains(where: { !$0.changedSubscriptionResults.isEmpty }) {
            return true
        }
        return globalSubscriptionResultsByServer.values.contains { list in
            list.contains(where: \.hasNotableAlert)
        }
    }

    var hasAnyGlobalSubscriptionChanges: Bool {
        hasAnyUnreadSubscriptionAlerts
    }

    func globalSubscriptionResult(serverKey: String, resultID: String) -> SubscribedFolderCheckResult? {
        globalSubscriptionResultsByServer[serverKey]?.first(where: { $0.id == resultID })
    }

    func checkAllSubscriptionsAcrossServers(isLaunchAuto: Bool = false) async {
        guard !isCheckingAllSubscriptions else { return }
        if isLaunchAuto {
            guard settings.enableDirectorySnapshots && settings.autoCheckSubscriptionsOnLaunch else { return }
        }
        let allSubs = subscriptionStore.allSubscriptions()
        guard !allSubs.isEmpty else { return }

        let grouped = Dictionary(grouping: allSubs, by: \.serverKey)
        isCheckingAllSubscriptions = true
        defer { isCheckingAllSubscriptions = false }

        let timeoutSec = settings.connectionTimeoutSeconds
        let maxDepth = max(settings.subfolderScanDepth, 6)
        let maxDirsPerSub = 512

        var totalChecked = 0
        var totalUpdatedFolders = 0

        for (serverKey, subs) in grouped.sorted(by: { $0.key < $1.key }) {
            if Task.isCancelled { break }
            guard let profile = savedProfile(forServerKey: serverKey),
                  profile.protocolType.supportsDirectoryListing else { continue }

            // If a connected pane already has this server open, delegate to it so we don't clash on 1-slot servers.
            if let openPane = connectedPane(forServerKey: serverKey) {
                await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                    var resumed = false
                    openPane.checkSubscribedFolders(manual: false, autoOpenSheetOnChanges: false) {
                        if !resumed {
                            resumed = true
                            cont.resume()
                        }
                    }
                }
                let paneRes = openPane.subscriptionResults
                globalSubscriptionResultsByServer[serverKey] = paneRes
                totalChecked += paneRes.count
                totalUpdatedFolders += paneRes.filter(\.hasNotableAlert).count
                subscriptionRevision &+= 1
                continue
            }

            let secret = vault.getSecret(for: profile.id.uuidString) ?? ""
            let tempClient = RemoteClientFactory.makeClient(profile: profile, timeoutSeconds: timeoutSec)
            let encOverride = profile.preferredEncoding
            do {
                _ = try await tempClient.connect(secret: secret) { _, _ in }
            } catch {
                await tempClient.disconnect()
                continue
            }

            var serverResults: [SubscribedFolderCheckResult] = []
            for sub in subs {
                if Task.isCancelled { break }
                let normRoot = ListingParser.normalizeRemotePath(sub.path)
                var queue: [(path: String, name: String, depth: Int, parentWasNew: Bool)] = [
                    (normRoot, sub.folderName, 0, false)
                ]
                var visited = Set<String>()
                var newlyAddedDirPaths = Set<String>()
                var subpathDiffs: [SubfolderUpdateSummary] = []
                var rawSnapshots: [String: [RemoteItem]] = [:]
                var rootFirstBaseline = false
                var rootError: String?
                var scanned = 0

                while let next = queue.first, scanned < maxDirsPerSub {
                    if Task.isCancelled { break }
                    queue.removeFirst()
                    guard visited.insert(next.path).inserted else { continue }

                    do {
                        let res = try await tempClient.listDirectoryForIndex(path: next.path, encodingOverride: encOverride) { _, _ in }
                        scanned += 1
                        let listedNorm = ListingParser.normalizeRemotePath(res.path)
                        rawSnapshots[listedNorm] = res.items
                        remoteIndexStore.updateDirectory(serverKey: serverKey, dirPath: res.path, items: res.items, persist: false)

                        let isUnderNewParent = next.parentWasNew || newlyAddedDirPaths.contains(next.path)
                        let diff = snapshotStore.inspectSubscribedDiff(
                            serverKey: serverKey,
                            path: res.path,
                            items: res.items,
                            parentWasNewlyAdded: isUnderNewParent,
                            persistFirstBaseline: false
                        )

                        if next.depth == 0 && diff.isFirstVisit {
                            rootFirstBaseline = true
                        }
                        if !diff.isFirstVisit {
                            for addedItem in diff.addedItems where addedItem.isDirectory && !addedItem.isSymlink {
                                newlyAddedDirPaths.insert(ListingParser.normalizeRemotePath(addedItem.path))
                            }
                        }
                        if diff.hasChanges {
                            subpathDiffs.append(SubfolderUpdateSummary(
                                folderName: next.name,
                                folderPath: listedNorm,
                                isFirstVisit: false,
                                baselineDate: diff.baselineDate,
                                addedItems: diff.addedItems,
                                modifiedItems: diff.modifiedItems,
                                removedEntries: diff.removedEntries
                            ))
                        }

                        if next.depth < maxDepth {
                            for child in res.items where child.isDirectory && !child.isSymlink && child.name != ".git" {
                                let childNorm = ListingParser.normalizeRemotePath(child.path)
                                if !visited.contains(childNorm) {
                                    let childIsNew = isUnderNewParent || newlyAddedDirPaths.contains(childNorm)
                                    queue.append((childNorm, child.name, next.depth + 1, childIsNew))
                                }
                            }
                        }
                    } catch {
                        if Task.isCancelled { break }
                        if next.depth == 0 {
                            rootError = settings.t("sub.errFolderMissing")
                        }
                    }
                }

                let checkedAt = Date()
                let totalChanges = subpathDiffs.reduce(0) { $0 + $1.changeCount }
                subscriptionStore.updateCheckMetadata(
                    serverKey: serverKey,
                    path: normRoot,
                    checkedAt: checkedAt,
                    changeCount: totalChanges,
                    persist: false
                )
                var updatedSub = sub
                updatedSub.lastCheckedAt = checkedAt
                updatedSub.lastChangeCount = totalChanges
                serverResults.append(SubscribedFolderCheckResult(
                    subscription: updatedSub,
                    checkedAt: checkedAt,
                    isFirstBaseline: rootFirstBaseline,
                    errorMessage: rootError,
                    subpathDiffs: subpathDiffs.sorted { $0.folderPath.localizedStandardCompare($1.folderPath) == .orderedAscending },
                    rawScannedSnapshots: rawSnapshots
                ))
            }

            await tempClient.disconnect()
            snapshotStore.flushAsync()
            subscriptionStore.flushAsync()
            remoteIndexStore.flushAsync(serverKey: serverKey)

            globalSubscriptionResultsByServer[serverKey] = serverResults
            if let openPane = connectedPane(forServerKey: serverKey) {
                openPane.applyExternalSubscriptionResults(serverResults)
            }
            totalChecked += serverResults.count
            totalUpdatedFolders += serverResults.filter(\.hasNotableAlert).count
            subscriptionRevision &+= 1
        }

        if totalChecked > 0 {
            if totalUpdatedFolders > 0 {
                showToast(settings.tf("sub.toastLaunchUpdates", totalUpdatedFolders))
            } else if !isLaunchAuto {
                showToast(settings.tf("sub.toastLaunchAllClean", totalChecked))
            }
        }
    }

    func acknowledgeGlobalSubscriptionResult(serverKey: String, resultID: String, showToast: Bool = true) {
        if let openPane = connectedPane(forServerKey: serverKey),
           openPane.subscriptionResults.contains(where: { $0.id == resultID }) {
            openPane.acknowledgeSubscriptionResult(resultID, showToast: showToast)
            return
        }
        guard var list = globalSubscriptionResultsByServer[serverKey],
              let idx = list.firstIndex(where: { $0.id == resultID }) else { return }
        let target = list[idx]
        for (path, items) in target.rawScannedSnapshots {
            _ = snapshotStore.acknowledge(serverKey: serverKey, path: path, currentItems: items)
        }
        subscriptionStore.updateCheckMetadata(
            serverKey: serverKey,
            path: target.subscription.path,
            checkedAt: Date(),
            changeCount: 0,
            persist: true
        )
        list[idx].subpathDiffs = []
        list[idx].errorMessage = nil
        list[idx].subscription.lastChangeCount = 0
        globalSubscriptionResultsByServer[serverKey] = list
        subscriptionRevision &+= 1
        if showToast {
            self.showToast(settings.t("vm.baselineSaved"))
        }
    }

    func acknowledgeAllGlobalSubscriptionResults() {
        for pane in remotePanes where !pane.changedSubscriptionResults.isEmpty {
            pane.acknowledgeAllSubscriptionResults()
        }
        for (serverKey, list) in globalSubscriptionResultsByServer {
            for r in list where r.hasNotableAlert {
                acknowledgeGlobalSubscriptionResult(serverKey: serverKey, resultID: r.id, showToast: false)
            }
        }
        showToast(settings.t("vm.baselineSaved"))
    }

    func connectedPane(forServerKey serverKey: String) -> RemotePaneSession? {
        remotePanes.first { $0.isConnected && $0.activeProfile?.snapshotServerKey == serverKey }
    }

    func savedProfile(forServerKey serverKey: String) -> ConnectionProfile? {
        profiles.first { $0.snapshotServerKey == serverKey }
    }

    /// One-click jumps to a subscribed folder: switches pane if already connected, connects saved profile if offline,
    /// or opens the connection sheet prefilled from `serverKey` if no saved bookmark matches.
    func jumpToSubscribedFolder(_ sub: SubscribedFolder) {
        if let pane = connectedPane(forServerKey: sub.serverKey) {
            selectRemotePane(pane.id)
            Task { await pane.loadRemoteDirectory(path: sub.path) }
            return
        }

        if let profile = savedProfile(forServerKey: sub.serverKey) {
            if !activeRemotePane.isConnected {
                selectRemotePane(activeRemotePane.id)
                Task { await activeRemotePane.connect(to: profile, initialPathOverride: sub.path) }
            } else if let idlePane = remotePanes.first(where: { !$0.isConnected }) {
                selectRemotePane(idlePane.id)
                Task { await idlePane.connect(to: profile, initialPathOverride: sub.path) }
            } else if remotePanes.count < 4 {
                _ = addRemotePane(connectProfile: profile, initialPath: sub.path)
            } else {
                selectRemotePane(activeRemotePane.id)
                Task { await activeRemotePane.connect(to: profile, initialPathOverride: sub.path) }
            }
            return
        }

        // No saved profile matches: parse `scheme://user@host:port` to prefill connection sheet.
        var prefilled = ConnectionProfile(name: sub.serverDisplayName, initialPath: sub.path)
        if let comps = URLComponents(string: sub.serverKey) {
            if let scheme = comps.scheme?.lowercased(), let parsedProto = ProtocolType(rawValue: scheme) {
                prefilled.protocolType = parsedProto
                prefilled.port = comps.port ?? parsedProto.defaultPort
            }
            if let user = comps.user {
                if user == "anonymous" && prefilled.protocolType.isFTPFamily {
                    prefilled.isAnonymous = true
                } else if prefilled.protocolType == .s3 {
                    prefilled.s3AccessKeyID = user
                } else {
                    prefilled.username = user
                }
            }
            if prefilled.protocolType == .s3 {
                if let host = comps.host, !host.isEmpty {
                    prefilled.s3Endpoint = "https://\(host)"
                }
                let bucket = comps.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                if !bucket.isEmpty {
                    prefilled.s3Bucket = bucket
                }
            } else if let host = comps.host {
                prefilled.host = host
            }
        }
        editingProfile = prefilled
        editingProfileSecret = ""
        showConnectionSheet = true
        showToast(settings.tf("sub.profileNotFoundPrefilled", sub.serverDisplayName))
    }

    func selectRemotePane(_ id: UUID) {
        guard remotePanes.contains(where: { $0.id == id }) else { return }
        if activeRemotePaneID != id {
            activeRemotePaneID = id
        }
        if focusedSide != .remote {
            focusedSide = .remote
        }
    }

    func focusLocalPane(_ id: UUID) {
        guard localPanes.contains(where: { $0.id == id }) else { return }
        if activeLocalPaneID != id {
            activeLocalPaneID = id
        }
        if focusedSide != .local {
            focusedSide = .local
        }
    }

    func isProfileConnected(_ profileID: UUID) -> Bool {
        remotePanes.contains { $0.isConnected && $0.activeProfile?.id == profileID }
    }

    var isConnected: Bool { activeRemotePane.isConnected }
    var isConnecting: Bool { activeRemotePane.isConnecting }
    var connectedRemotePanes: [RemotePaneSession] { remotePanes.filter(\.isConnected) }
    var hasAnyConnectedRemotePane: Bool { remotePanes.contains(where: \.isConnected) }
    var activeProfile: ConnectionProfile? { activeRemotePane.activeProfile }
    var remotePath: String { activeRemotePane.remotePath }
    var canListDirectory: Bool { activeRemotePane.canListDirectory }
    var displayedRemoteItems: [RemoteItem] { activeRemotePane.displayedRemoteItems }
    var selectedRemoteIDs: Set<String> {
        get { activeRemotePane.selectedRemoteIDs }
        set { activeRemotePane.selectedRemoteIDs = newValue }
    }
    var currentDiff: DirectoryDiffResult? { activeRemotePane.currentDiff }
    var showOnlyChanged: Bool {
        get { activeRemotePane.showOnlyChanged }
        set { activeRemotePane.showOnlyChanged = newValue }
    }
    var isScanningSubfolders: Bool { activeRemotePane.isScanningSubfolders }
    var subfolderSummaries: [SubfolderUpdateSummary] { activeRemotePane.subfolderSummaries }

    var activeTransferCount: Int {
        transfers.filter { $0.status == .queued || $0.status == .running }.count
    }

    var primaryLocalDirectoryURL: URL {
        if let active = localPanes.first(where: { $0.id == activeLocalPaneID }) {
            return active.directoryURL
        }
        return localPanes.first?.directoryURL ?? FileManager.default.homeDirectoryForCurrentUser
    }

    static func paneBadge(_ index: Int) -> String {
        let badges = ["①", "②", "③", "④"]
        return (index >= 0 && index < badges.count) ? badges[index] : "\(index + 1)"
    }

    func paneDisplayLabel(at index: Int) -> String {
        guard index >= 0 && index < localPanes.count else { return "" }
        let name = localPanes[index].directoryURL.lastPathComponent
        let clean = name.isEmpty ? "/" : name
        return "\(Self.paneBadge(index)) \(clean)"
    }

    func remotePaneDisplayLabel(at index: Int) -> String {
        guard index >= 0 && index < remotePanes.count else { return "" }
        let pane = remotePanes[index]
        let badge = Self.paneBadge(index)
        if pane.isConnected, let prof = pane.activeProfile {
            return "\(badge) \(prof.displayTitle)"
        }
        return "\(badge) \(settings.t("remote.disconnected"))"
    }

    init() {
        let fallbackDownloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
        var restored: [LocalPaneState] = []
        for rawPath in AppSettings.shared.savedLocalPanePaths.prefix(4) {
            if let validURL = Self.resolveExistingDirectoryOrParent(path: rawPath, fallback: fallbackDownloads) {
                restored.append(LocalPaneState(directoryURL: validURL))
            }
        }
        if restored.isEmpty {
            restored.append(LocalPaneState(directoryURL: fallbackDownloads))
        }
        self.localPanes = restored
        self.activeLocalPaneID = restored[0].id
        self.globalLocalTargetPaneID = restored[0].id
        self.profiles = profileStore.loadProfiles()
        self.transfers = historyStore.loadTransfers()
        self.logs = historyStore.loadLogs()

        let firstRemote = RemotePaneSession(workspace: self)
        self.remotePanes = [firstRemote]
        self.activeRemotePaneID = firstRemote.id
        self.globalRemoteTargetPaneID = firstRemote.id
        observeRemotePane(firstRemote)

        refreshAllLocalPanes()
        persistLocalPanes()

        WorkspaceRegistry.shared.register(self)
        autoIndexSettingCancellable = settings.$autoBuildSearchIndexOnConnect
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] enabled in
                guard let self else { return }
                if enabled {
                    for pane in self.remotePanes where pane.isConnected && pane.canListDirectory && !pane.isBuildingRemoteIndex && !pane.remoteIndexCompleted {
                        pane.startAutoIndexingFromSettingToggle()
                    }
                } else {
                    for pane in self.remotePanes where pane.isAutoBackgroundIndexing {
                        Task { await pane.pauseAutoBackgroundIndexing() }
                    }
                }
            }
        localAutoIndexSettingCancellable = settings.$autoBuildLocalSearchIndex
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] enabled in
                guard let self else { return }
                if enabled {
                    self.userStoppedLocalIndex = false
                    if !self.isBuildingLocalIndex &&
                        (!self.localSearchIndexStore.isCompleted || !self.localSearchIndexStore.matchesShowHidden(self.settings.showHiddenLocalFiles)) {
                        self.startWholeMacLocalIndex(priorityRoot: self.primaryLocalDirectoryURL.standardizedFileURL.path, resume: true)
                    }
                } else if self.isBuildingLocalIndex {
                    self.stopLocalIndexing()
                }
            }
        indexConcurrencySettingCancellable = Publishers.CombineLatest(
            settings.$remoteIndexConcurrencyMode.removeDuplicates(),
            settings.$remoteIndexManualConcurrency.removeDuplicates()
        )
        .dropFirst()
        .debounce(for: .milliseconds(350), scheduler: DispatchQueue.main)
        .sink { [weak self] _, _ in
            guard let self else { return }
            for pane in self.remotePanes where pane.isConnected && pane.canListDirectory && pane.isBuildingRemoteIndex {
                Task { await pane.restartActiveIndexingForConcurrencyChange() }
            }
        }
        startLocalIndexPersistenceAndMonitor()
        if !Self.didRunLaunchSubscriptionCheck &&
            settings.enableDirectorySnapshots &&
            settings.autoCheckSubscriptionsOnLaunch &&
            !subscriptionStore.allSubscriptions().isEmpty {
            Self.didRunLaunchSubscriptionCheck = true
            launchSubscriptionTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(700))
                guard let self, !Task.isCancelled else { return }
                await self.checkAllSubscriptionsAcrossServers(isLaunchAuto: true)
            }
        }
        profilesObserver = NotificationCenter.default.addObserver(
            forName: .yuanFTPProfilesDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.profiles = self.profileStore.loadProfiles()
            }
        }
    }

    private func observeRemotePane(_ pane: RemotePaneSession) {
        let structuralChanges = Publishers.MergeMany([
            pane.$isConnected.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            pane.$isConnecting.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            pane.$remotePath.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            pane.$activeProfile.map { $0?.id }.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            pane.$selectedRemoteIDs.map(\.count).removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            pane.$remoteItems.map(\.count).removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            pane.$isScanningSubfolders.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            pane.$subscriptionResults.map { $0.filter(\.hasNotableAlert).count }.removeDuplicates().map { _ in () }.eraseToAnyPublisher()
        ])
        remotePaneCancellables[pane.id] = structuralChanges.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
    }

    private func startLocalIndexPersistenceAndMonitor() {
        let store = localSearchIndexStore
        let priorityPath = primaryLocalDirectoryURL.standardizedFileURL.path

        let monitor = LocalFileSystemMonitor { [weak self] changedPaths in
            let didMutate = store.applyFilesystemChanges(paths: changedPaths, showHidden: AppSettings.shared.showHiddenLocalFiles)
            Task { @MainActor [weak self] in
                guard let self else { return }
                if didMutate {
                    self.globalLocalSearchScannedCount = store.entryCount
                }
                let openDirs = self.localPanes.map { $0.directoryURL.standardizedFileURL.path }
                let touchesOpenPane = changedPaths.contains { raw in
                    let p = URL(fileURLWithPath: raw).standardizedFileURL.path
                    let parent = (p as NSString).deletingLastPathComponent
                    return openDirs.contains(p) || openDirs.contains(parent)
                }
                if touchesOpenPane {
                    self.scheduleRefreshAllLocalPanes(delayMs: 120)
                }
                if didMutate &&
                    self.showLocalGlobalSearch &&
                    !self.globalLocalSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    self.triggerGlobalLocalSearch()
                }
            }
        }
        let extraRoots = localPanes.map { $0.directoryURL.standardizedFileURL.path }
        monitor.start(extraRoots: extraRoots)
        localFSMonitor = monitor
        for pane in localPanes {
            watchLocalPaneDirectory(id: pane.id, url: pane.directoryURL)
        }

        // Load zero-copy mmap binary cache immediately (<1 ms); only auto-crawl if the dedicated toggle is ON.
        Task { [weak self] in
            let loaded = await Task.detached(priority: .userInitiated) {
                store.loadFromDiskIfNeeded()
            }.value
            guard let self else { return }
            if loaded {
                self.globalLocalSearchScannedCount = store.entryCount
                if store.isCompleted && store.matchesShowHidden(self.settings.showHiddenLocalFiles) {
                    self.globalLocalSearchCompleted = true
                    self.globalLocalSearchProgress = 1.0
                }
                if self.settings.autoBuildLocalSearchIndex && !self.isBuildingLocalIndex && !self.userStoppedLocalIndex {
                    let staleSeconds = store.lastUpdatedAt.map { Date().timeIntervalSince($0) } ?? .infinity
                    if staleSeconds > 86_400 || !store.isCompleted || !store.matchesShowHidden(self.settings.showHiddenLocalFiles) {
                        self.startWholeMacLocalIndex(priorityRoot: priorityPath, resume: false, isSilentRefresh: true)
                    }
                }
            } else if self.settings.autoBuildLocalSearchIndex && !self.isBuildingLocalIndex && !self.userStoppedLocalIndex {
                self.startWholeMacLocalIndex(priorityRoot: priorityPath, resume: true, isSilentRefresh: false)
            }
        }
    }

    private func stopWatchingLocalPane(id: UUID) {
        if let src = paneDirWatchers.removeValue(forKey: id) {
            src.cancel()
        }
        paneDirWatchFDs.removeValue(forKey: id)
    }

    private func stopAllLocalPaneWatchers() {
        for (_, src) in paneDirWatchers {
            src.cancel()
        }
        paneDirWatchers.removeAll()
        paneDirWatchFDs.removeAll()
    }

    /// Attaches a kernel `kqueue` (`EVFILT_VNODE`) watcher to an open local pane folder
    /// so external creates/renames/deletes update both the pane and search index in <5ms.
    private func watchLocalPaneDirectory(id: UUID, url: URL) {
        stopWatchingLocalPane(id: id)
        let dirPath = url.standardizedFileURL.path
        let fd = Darwin.open(dirPath, O_EVTONLY)
        guard fd >= 0 else { return }
        let src = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .delete, .extend],
            queue: DispatchQueue.global(qos: .utility)
        )
        let store = localSearchIndexStore
        src.setEventHandler { [weak self] in
            guard let self else { return }
            let didMutate = store.reconcileDirectory(dirPath, showHidden: AppSettings.shared.showHiddenLocalFiles)
            Task { @MainActor [weak self] in
                guard let self else { return }
                if didMutate {
                    self.globalLocalSearchScannedCount = store.entryCount
                }
                self.scheduleRefreshAllLocalPanes(delayMs: 60)
                if didMutate &&
                    self.showLocalGlobalSearch &&
                    !self.globalLocalSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    self.runInstantLocalSearchOnly()
                }
            }
        }
        src.setCancelHandler {
            Darwin.close(fd)
        }
        paneDirWatchers[id] = src
        paneDirWatchFDs[id] = fd
        src.resume()
    }

    func cleanupForWindowClose() async {
        stopAllLocalPaneWatchers()
        localFSMonitor?.stop()
        localFSMonitor = nil
        autoIndexSettingCancellable?.cancel()
        autoIndexSettingCancellable = nil
        localAutoIndexSettingCancellable?.cancel()
        localAutoIndexSettingCancellable = nil
        indexConcurrencySettingCancellable?.cancel()
        indexConcurrencySettingCancellable = nil
        localRefreshCoalesceTask?.cancel()
        localRefreshCoalesceTask = nil
        localIndexCancelFlag.cancel()
        localIndexTask?.cancel()
        localIndexTask = nil
        for (_, task) in localSizeTasks {
            task.cancel()
        }
        localSizeTasks.removeAll()
        globalLocalSearchTask?.cancel()
        globalLocalSearchTask = nil
        launchSubscriptionTask?.cancel()
        launchSubscriptionTask = nil
        let store = localSearchIndexStore
        await Task.detached(priority: .utility) {
            store.flushIfDirty()
        }.value
        if let observer = profilesObserver {
            NotificationCenter.default.removeObserver(observer)
            profilesObserver = nil
        }
        for pane in remotePanes {
            await pane.disconnect()
        }
        remotePaneCancellables.removeAll()
        flushHistoryPersistence()
        let localIdxStore = localSearchIndexStore
        let snapStore = snapshotStore
        let subStore = subscriptionStore
        let sizeStore = localFolderSizeStore
        await Task.detached(priority: .utility) {
            localIdxStore.saveToDiskNow()
            snapStore.flush()
            subStore.flush()
            sizeStore.flush()
        }.value
        WorkspaceRegistry.shared.unregister(windowID)
        if WorkspaceRegistry.shared.activeWindowCount == 0 {
            let previewDir = FileManager.default.temporaryDirectory.appendingPathComponent("YuanFTPPreview", isDirectory: true)
            try? FileManager.default.removeItem(at: previewDir)
        }
    }

    private static func resolveExistingDirectoryOrParent(path: String, fallback: URL) -> URL? {
        let fm = FileManager.default
        var current = URL(fileURLWithPath: (path as NSString).expandingTildeInPath).standardizedFileURL
        while true {
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: current.path, isDirectory: &isDir), isDir.boolValue {
                return current
            }
            let parent = current.deletingLastPathComponent()
            if parent.path == current.path {
                return fallback
            }
            current = parent
        }
    }

    // MARK: - Remote Multi-Pane Management (1–4 side-by-side)

    @discardableResult
    func addRemotePane(connectProfile: ConnectionProfile? = nil, initialPath: String? = nil) -> RemotePaneSession? {
        guard remotePanes.count < 4 else {
            showToast(settings.t("vm.maxPanes"))
            return nil
        }
        let pane = RemotePaneSession(workspace: self)
        remotePanes.append(pane)
        observeRemotePane(pane)
        activeRemotePaneID = pane.id
        if let connectProfile {
            Task { await pane.connect(to: connectProfile, initialPathOverride: initialPath) }
        }
        return pane
    }

    func closeRemotePane(id: UUID) {
        guard remotePanes.count > 1,
              let idx = remotePanes.firstIndex(where: { $0.id == id }) else { return }
        let removed = remotePanes.remove(at: idx)
        remotePaneCancellables.removeValue(forKey: id)?.cancel()
        if !remotePanes.contains(where: { $0.id == activeRemotePaneID }), let first = remotePanes.first {
            activeRemotePaneID = first.id
        }
        if globalRemoteTargetPaneID == id {
            globalRemoteTargetPaneID = activeRemotePaneID
        }
        if subfolderSheetRemotePaneID == id {
            subfolderSheetRemotePaneID = activeRemotePaneID
        }
        if subscriptionSheetRemotePaneID == id {
            subscriptionSheetRemotePaneID = activeRemotePaneID
        }
        Task { await removed.disconnect() }
    }

    // MARK: - Inline Global Search Coordination

    func targetRemotePaneForGlobalSearch() -> RemotePaneSession {
        if let id = globalRemoteTargetPaneID,
           let pane = remotePanes.first(where: { $0.id == id }) {
            return pane
        }
        return activeRemotePane
    }

    func openRemoteGlobalSearch(initialQuery: String = "", paneID: UUID? = nil) {
        let targetID = paneID ?? activeRemotePaneID
        globalRemoteTargetPaneID = targetID
        showRemoteGlobalSearch = true
        let target = remotePane(id: targetID) ?? activeRemotePane
        if !initialQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            target.globalRemoteSearchQuery = initialQuery
        }
        target.onGlobalRemoteSearchQueryChanged()
    }

    func openLocalGlobalSearch(initialQuery: String = "", paneID: UUID? = nil) {
        globalLocalTargetPaneID = paneID ?? activeLocalPaneID
        showLocalGlobalSearch = true
        if let p = latestLocalCrawlProgress, isBuildingLocalIndex {
            localIndexPhase = p.phase
            globalLocalSearchScannedCount = p.scannedCount
            globalLocalSearchProgress = p.progress
            localIndexCurrentPath = p.currentPath
        }
        if !initialQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            globalLocalSearchQuery = initialQuery
        }
        if settings.autoBuildLocalSearchIndex &&
            !isBuildingLocalIndex &&
            !userStoppedLocalIndex &&
            (!localSearchIndexStore.isCompleted || !localSearchIndexStore.matchesShowHidden(settings.showHiddenLocalFiles)) {
            startWholeMacLocalIndex(priorityRoot: targetLocalPaneForGlobalSearch()?.directoryURL.standardizedFileURL.path, resume: true)
        }
        triggerGlobalLocalSearch()
    }

    // MARK: - Active Remote Pane Forwarding

    func connect(to profile: ConnectionProfile, secretOverride: String? = nil) async {
        await activeRemotePane.connect(to: profile, secretOverride: secretOverride)
    }

    func disconnect() async {
        await activeRemotePane.disconnect()
    }

    func loadRemoteDirectory(path: String) async {
        await activeRemotePane.loadRemoteDirectory(path: path)
    }

    func refreshRemote() async {
        await activeRemotePane.refreshRemote()
    }

    func scanSubfolderUpdates() async {
        await activeRemotePane.scanSubfolderUpdates()
    }

    func requestDownloads(items: [RemoteItem], openWhenDone: Bool = false, explicitDestination: URL? = nil, useMultiEndpoint: Bool? = nil) {
        activeRemotePane.requestDownloads(items: items, openWhenDone: openWhenDone, explicitDestination: explicitDestination, useMultiEndpoint: useMultiEndpoint)
    }

    func requestDownloads(from pane: RemotePaneSession, items: [RemoteItem], openWhenDone: Bool = false, explicitDestination: URL? = nil, useMultiEndpoint: Bool? = nil) {
        pane.requestDownloads(items: items, openWhenDone: openWhenDone, explicitDestination: explicitDestination, useMultiEndpoint: useMultiEndpoint)
    }

    func enqueueDownloads(items: [RemoteItem], destinationDir: URL? = nil, openWhenDone: Bool = false, useMultiEndpoint: Bool? = nil, sourceRemotePaneID: UUID? = nil) {
        let pane = remotePane(id: sourceRemotePaneID) ?? activeRemotePane
        pane.enqueueDownloads(items: items, destinationDir: destinationDir, openWhenDone: openWhenDone, useMultiEndpoint: useMultiEndpoint)
    }

    func enqueueUploads(urls: [URL], targetRemoteDir: String? = nil, targetPaneID: UUID? = nil) {
        let target: RemotePaneSession?
        if let targetPaneID, let found = remotePane(id: targetPaneID), found.isConnected {
            target = found
        } else if activeRemotePane.isConnected {
            target = activeRemotePane
        } else {
            target = remotePanes.first(where: \.isConnected)
        }
        guard let target else {
            showToast(settings.t("vm.connectFirst"))
            return
        }
        selectRemotePane(target.id)
        target.enqueueUploads(urls: urls, targetRemoteDir: targetRemoteDir)
    }

    func notifyRemoteMutation(serverKey: String?, path: String, originPaneID: UUID) {
        guard let serverKey else { return }
        let normPath = ListingParser.normalizeRemotePath(path)
        for pane in remotePanes where pane.id != originPaneID && pane.isConnected && pane.canListDirectory {
            guard pane.activeProfile?.snapshotServerKey == serverKey else { continue }
            if ListingParser.normalizeRemotePath(pane.remotePath) == normPath {
                Task { await pane.refreshRemote() }
            }
        }
    }

    func syncAcknowledgedPathsAcrossPanes(
        serverKey: String,
        acknowledgedItemsByPath: [String: [RemoteItem]],
        acknowledgedSubscriptionID: String?,
        originPaneID: UUID
    ) {
        for pane in remotePanes where pane.id != originPaneID && pane.isConnected {
            guard pane.activeProfile?.snapshotServerKey == serverKey else { continue }
            pane.applyExternalAcknowledgement(
                acknowledgedItemsByPath: acknowledgedItemsByPath,
                acknowledgedSubscriptionID: acknowledgedSubscriptionID
            )
        }
    }

    func chooseCustomDownloadFolderAndEnqueue(items: [RemoteItem], openWhenDone: Bool = false, useMultiEndpoint: Bool? = nil, sourceRemotePaneID: UUID? = nil) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = primaryLocalDirectoryURL
        panel.prompt = settings.t("vm.promptDownloadHere")
        if panel.runModal() == .OK, let url = panel.url {
            settings.recordRecentLocalDirectory(url.path)
            enqueueDownloads(items: items, destinationDir: url, openWhenDone: openWhenDone, useMultiEndpoint: useMultiEndpoint, sourceRemotePaneID: sourceRemotePaneID)
        }
    }

    func presentNewRemoteFolder(paneID: UUID) {
        selectRemotePane(paneID)
        newFolderRemotePaneID = paneID
        newFolderName = ""
        showNewFolderAlert = true
    }

    func createRemoteFolder() async {
        let target = remotePane(id: newFolderRemotePaneID) ?? activeRemotePane
        let name = newFolderName
        newFolderName = ""
        await target.createRemoteFolder(name: name)
    }

    func presentRenameRemoteItem(_ item: RemoteItem, paneID: UUID) {
        selectRemotePane(paneID)
        renameRemotePaneID = paneID
        renameItemTarget = item
        renameText = item.name
        showRenameAlert = true
    }

    func performRename() async {
        guard let item = renameItemTarget else { return }
        let target = remotePane(id: renameRemotePaneID) ?? activeRemotePane
        let name = renameText
        renameItemTarget = nil
        renameText = ""
        await target.performRename(target: item, newName: name)
    }

    func requestDeleteRemoteItems(ids: Set<String>, paneID: UUID? = nil) {
        let target = remotePane(id: paneID) ?? activeRemotePane
        let targets = target.displayedRemoteItems.filter { ids.contains($0.id) }
        guard !targets.isEmpty else { return }
        selectRemotePane(target.id)
        pendingDeleteRemotePaneID = target.id
        pendingDeleteItems = targets
        showDeleteConfirmAlert = true
    }

    func confirmDeletePendingRemoteItems() async {
        let targets = pendingDeleteItems
        let paneID = pendingDeleteRemotePaneID
        pendingDeleteItems = []
        pendingDeleteRemotePaneID = nil
        let target = remotePane(id: paneID) ?? activeRemotePane
        await target.deleteRemoteItems(targets)
    }

    func sendRawCommand() async {
        let cmd = rawCommandText
        rawCommandText = ""
        await activeRemotePane.sendRawCommand(cmd)
    }

    func openPreviewOrEdit(item: RemoteItem) async {
        await activeRemotePane.openPreviewOrEdit(item: item)
    }

    func savePreviewAndUpload(context: PreviewEditContext, newText: String) async {
        let target = remotePane(id: context.sourceRemotePaneID) ?? activeRemotePane
        await target.savePreviewAndUpload(context: context, newText: newText)
    }

    func chooseLocalFilesToUpload() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = settings.t("vm.promptUpload")
        if panel.runModal() == .OK {
            enqueueUploads(urls: panel.urls)
        }
    }

    // MARK: - Profile Management

    func presentNewConnection(defaultProtocol: ProtocolType = .ftp, targetPaneID: UUID? = nil) {
        if let targetPaneID {
            selectRemotePane(targetPaneID)
        }
        let defaultGroup: String
        switch defaultProtocol {
        case .tftp: defaultGroup = settings.t("vm.groupNetworkDevice")
        case .s3: defaultGroup = settings.t("vm.groupObjectStorage")
        default: defaultGroup = settings.t("vm.groupFileServer")
        }
        editingProfile = ConnectionProfile(
            name: "",
            group: defaultGroup,
            protocolType: defaultProtocol
        )
        editingProfileSecret = ""
        showConnectionSheet = true
    }

    func presentEditProfile(_ profile: ConnectionProfile) {
        editingProfile = profile
        editingProfileSecret = vault.getSecret(for: profile.id.uuidString) ?? ""
        showConnectionSheet = true
    }

    func saveProfile(_ profile: ConnectionProfile, secret: String, connectNow: Bool) {
        var updated = profile
        if updated.name.trimmingCharacters(in: .whitespaces).isEmpty {
            updated.name = updated.displayTitle
        }
        if let idx = profiles.firstIndex(where: { $0.id == updated.id }) {
            profiles[idx] = updated
        } else {
            profiles.append(updated)
        }
        profileStore.saveProfiles(profiles)
        vault.setSecret(secret, for: updated.id.uuidString)
        NotificationCenter.default.post(name: .yuanFTPProfilesDidChange, object: nil)
        showConnectionSheet = false
        if connectNow {
            Task { await activeRemotePane.connect(to: updated, secretOverride: secret) }
        }
    }

    func deleteProfile(_ profile: ConnectionProfile) {
        profiles.removeAll { $0.id == profile.id }
        profileStore.saveProfiles(profiles)
        vault.removeSecret(for: profile.id.uuidString)
        NotificationCenter.default.post(name: .yuanFTPProfilesDidChange, object: nil)
        if selectedProfileID == profile.id {
            selectedProfileID = nil
        }
    }

    func duplicateProfile(_ profile: ConnectionProfile) {
        var copy = profile
        copy.id = UUID()
        copy.name = "\(profile.displayTitle) \(settings.t("vm.copySuffix"))"
        let sec = vault.getSecret(for: profile.id.uuidString) ?? ""
        profiles.append(copy)
        profileStore.saveProfiles(profiles)
        if !sec.isEmpty {
            vault.setSecret(sec, for: copy.id.uuidString)
        }
        NotificationCenter.default.post(name: .yuanFTPProfilesDidChange, object: nil)
    }

    var groupedProfiles: [(group: String, items: [ConnectionProfile])] {
        let fallbackGroup = settings.t("vm.groupCommon")
        let grouped = Dictionary(grouping: profiles) { p in
            p.group.trimmingCharacters(in: .whitespaces).isEmpty ? fallbackGroup : p.group
        }
        return grouped.keys.sorted().map { key in
            (key, grouped[key]!.sorted { $0.displayTitle.localizedStandardCompare($1.displayTitle) == .orderedAscending })
        }
    }

    // MARK: - Local Multi-Pane Browser (1–4 Persistent Folders)

    private func persistLocalPanes() {
        let paths = localPanes.prefix(4).map { $0.directoryURL.path }
        settings.savedLocalPanePaths = paths
        if let first = paths.first {
            settings.defaultDownloadDirectory = first
        }
        if settings.multiPaneDownloadTarget >= localPanes.count {
            settings.multiPaneDownloadTarget = -1
        }
    }

    func addLocalPane(url: URL? = nil) {
        guard localPanes.count < 4 else {
            showToast(settings.t("vm.maxPanes"))
            return
        }
        let targetURL: URL
        if let url {
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else {
                showToast(settings.tf("vm.pathNotFound", url.path))
                return
            }
            targetURL = url.standardizedFileURL
        } else {
            let candidates: [URL] = [
                FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first,
                FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first,
                FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first,
                FileManager.default.homeDirectoryForCurrentUser
            ].compactMap { $0 }
            let existing = Set(localPanes.map { $0.directoryURL.path })
            targetURL = candidates.first { !existing.contains($0.path) } ?? primaryLocalDirectoryURL
        }
        let newPane = LocalPaneState(directoryURL: targetURL)
        localPanes.append(newPane)
        activeLocalPaneID = newPane.id
        refreshLocalPane(id: newPane.id)
        watchLocalPaneDirectory(id: newPane.id, url: targetURL)
        settings.recordRecentLocalDirectory(targetURL.path)
        persistLocalPanes()
    }

    func addLocalPaneWithPicker() {
        guard localPanes.count < 4 else {
            showToast(settings.t("vm.maxPanes"))
            return
        }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = primaryLocalDirectoryURL
        panel.prompt = settings.t("vm.promptNewPane")
        if panel.runModal() == .OK, let url = panel.url {
            addLocalPane(url: url)
        }
    }

    func closeLocalPane(id: UUID) {
        guard localPanes.count > 1,
              let removedIndex = localPanes.firstIndex(where: { $0.id == id }) else { return }
        stopWatchingLocalPane(id: id)
        localSizeTasks.removeValue(forKey: id)?.cancel()
        localPanes.remove(at: removedIndex)
        if !localPanes.contains(where: { $0.id == activeLocalPaneID }), let first = localPanes.first {
            activeLocalPaneID = first.id
        }
        settings.multiPaneDownloadTarget = AppSettings.adjustedDownloadTarget(
            currentTarget: settings.multiPaneDownloadTarget,
            removedPaneIndex: removedIndex,
            remainingPaneCount: localPanes.count
        )
        persistLocalPanes()
    }

    func refreshAllLocalPanes() {
        for pane in localPanes {
            refreshLocalPane(id: pane.id)
        }
    }

    func scheduleRefreshAllLocalPanes(delayMs: Int = 180) {
        localRefreshCoalesceTask?.cancel()
        localRefreshCoalesceTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(delayMs))
            guard let self, !Task.isCancelled else { return }
            self.refreshAllLocalPanes()
            self.localRefreshCoalesceTask = nil
        }
    }

    func refreshLocalPane(id: UUID) {
        guard let idx = localPanes.firstIndex(where: { $0.id == id }) else { return }
        let dirURL = localPanes[idx].directoryURL
        let fm = FileManager.default
        let showHidden = settings.showHiddenLocalFiles
        guard let urls = try? fm.contentsOfDirectory(
            at: dirURL,
            includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey],
            options: showHidden ? [] : [.skipsHiddenFiles]
        ) else {
            localPanes[idx].items = []
            return
        }

        var items: [LocalFileItem] = []
        var staleDirs: [(url: URL, mtime: Date?)] = []
        let allowAutoCalc = Self.shouldAutoCalculateLocalSubfolders(in: dirURL)
        for url in urls {
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey])
            let isDir = values?.isDirectory ?? false
            let isSym = values?.isSymbolicLink ?? false
            let size = Int64(values?.fileSize ?? 0)
            let mdate = values?.contentModificationDate
            var cachedSize: Int64?
            if isDir {
                if let lookup = localFolderSizeStore.lookup(path: url.standardizedFileURL.path, currentMtime: mdate) {
                    cachedSize = lookup.size
                    if allowAutoCalc && !isSym && !lookup.isFresh {
                        staleDirs.append((url: url, mtime: mdate))
                    }
                } else if allowAutoCalc && !isSym {
                    staleDirs.append((url: url, mtime: mdate))
                }
            }
            items.append(LocalFileItem(
                url: url,
                name: url.lastPathComponent,
                isDirectory: isDir,
                size: size,
                calculatedSize: cachedSize,
                modifiedAt: mdate
            ))
        }
        items.sort { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
        localPanes[idx].items = items
        localPanes[idx].pathInput = dirURL.path
        let validIDs = Set(items.map(\.id))
        localPanes[idx].selectedIDs = localPanes[idx].selectedIDs.intersection(validIDs)
        if !staleDirs.isEmpty {
            scheduleLocalFolderSizeCalculation(paneID: id, targets: staleDirs, markCalculating: false)
        }
        if !globalLocalSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            (globalLocalTargetPaneID ?? activeLocalPaneID) == id {
            triggerGlobalLocalSearch()
        }
    }

    private static func shouldAutoCalculateLocalSubfolders(in dirURL: URL) -> Bool {
        let p = dirURL.standardizedFileURL.path
        let home = URL(fileURLWithPath: NSHomeDirectory()).standardizedFileURL.path
        let skipped: Set<String> = [
            "/", "/System", "/Library", "/Volumes", "/Applications",
            "/Users", "/private", "/dev", "/cores", home
        ]
        return !skipped.contains(p)
    }

    func calculateLocalFolderSizes(paneID: UUID, urls: [URL]? = nil) {
        guard let idx = localPanes.firstIndex(where: { $0.id == paneID }) else { return }
        let selectedURLs = urls ?? localPanes[idx].items.filter(\.isDirectory).map(\.url)
        let allowedPaths = Set(selectedURLs.map { $0.standardizedFileURL.path })
        var targets: [(url: URL, mtime: Date?)] = []
        for item in localPanes[idx].items where item.isDirectory && allowedPaths.contains(item.url.standardizedFileURL.path) {
            targets.append((url: item.url, mtime: item.modifiedAt))
        }
        guard !targets.isEmpty else { return }
        scheduleLocalFolderSizeCalculation(paneID: paneID, targets: targets, markCalculating: true)
    }

    private func scheduleLocalFolderSizeCalculation(paneID: UUID, targets: [(url: URL, mtime: Date?)], markCalculating: Bool) {
        localSizeTasks[paneID]?.cancel()
        let limited = Array(targets.prefix(100))
        let limitedPaths = Set(limited.map { $0.url.standardizedFileURL.path })
        if markCalculating, let idx = localPanes.firstIndex(where: { $0.id == paneID }) {
            for itemIdx in localPanes[idx].items.indices {
                if limitedPaths.contains(localPanes[idx].items[itemIdx].url.standardizedFileURL.path) {
                    localPanes[idx].items[itemIdx].isCalculatingSize = true
                }
            }
        }

        let store = localFolderSizeStore
        localSizeTasks[paneID] = Task { [weak self] in
            guard let self else { return }
            defer {
                store.flushAsync()
                if markCalculating, let idx = self.localPanes.firstIndex(where: { $0.id == paneID }) {
                    for itemIdx in self.localPanes[idx].items.indices {
                        if limitedPaths.contains(self.localPanes[idx].items[itemIdx].url.standardizedFileURL.path),
                           self.localPanes[idx].items[itemIdx].isCalculatingSize {
                            self.localPanes[idx].items[itemIdx].isCalculatingSize = false
                        }
                    }
                }
                self.localSizeTasks.removeValue(forKey: paneID)
            }
            for target in limited {
                if Task.isCancelled { return }
                let targetPath = target.url.standardizedFileURL.path
                let computed = await Task.detached(priority: .utility) {
                    LocalFolderSizeStore.calculateDirectorySize(at: target.url)
                }.value
                guard !Task.isCancelled else { return }
                if let size = computed {
                    store.store(size: size, forPath: targetPath, dirMtime: target.mtime, persist: false)
                    self.applyCalculatedLocalSize(size, forPath: targetPath, paneID: paneID)
                } else {
                    self.clearLocalCalculatingFlag(forPath: targetPath, paneID: paneID)
                }
            }
        }
    }

    private func applyCalculatedLocalSize(_ size: Int64, forPath path: String, paneID: UUID) {
        if let paneIdx = localPanes.firstIndex(where: { $0.id == paneID }),
           let itemIdx = localPanes[paneIdx].items.firstIndex(where: { $0.url.standardizedFileURL.path == path }) {
            localPanes[paneIdx].items[itemIdx].calculatedSize = size
            localPanes[paneIdx].items[itemIdx].isCalculatingSize = false
        }
        if let hitIdx = globalLocalSearchResults.firstIndex(where: { $0.url.standardizedFileURL.path == path }) {
            globalLocalSearchResults[hitIdx].calculatedSize = size
            globalLocalSearchResults[hitIdx].isCalculatingSize = false
        }
    }

    private func clearLocalCalculatingFlag(forPath path: String, paneID: UUID) {
        if let paneIdx = localPanes.firstIndex(where: { $0.id == paneID }),
           let itemIdx = localPanes[paneIdx].items.firstIndex(where: { $0.url.standardizedFileURL.path == path }) {
            localPanes[paneIdx].items[itemIdx].isCalculatingSize = false
        }
    }

    func targetLocalPaneForGlobalSearch() -> LocalPaneState? {
        if let targetID = globalLocalTargetPaneID,
           let pane = localPanes.first(where: { $0.id == targetID }) {
            return pane
        }
        return localPanes.first(where: { $0.id == activeLocalPaneID }) ?? localPanes.first
    }

    func stopLocalIndexing() {
        userStoppedLocalIndex = true
        localIndexCancelFlag.cancel()
        localIndexTask?.cancel()
        localIndexTask = nil
        isBuildingLocalIndex = false
        localIndexPhase = 0
        localIndexCurrentPath = ""
        localIndexPaused = !localSearchIndexStore.isCompleted && localSearchIndexStore.hasPartialIndex
    }

    func clearLocalSearchIndexCache() {
        stopLocalIndexing()
        localSearchIndexStore.clear(removeDiskCache: true)
        globalLocalSearchScannedCount = 0
        globalLocalSearchCompleted = false
        globalLocalSearchProgress = 0.0
        localIndexPaused = false
        localIndexPhase = 0
        localIndexCurrentPath = ""
        globalLocalSearchResults = []
    }

    func rebuildLocalSearchIndex() {
        userStoppedLocalIndex = false
        localIndexPaused = false
        localIndexCancelFlag.cancel()
        localIndexTask?.cancel()
        localIndexTask = nil
        localSearchIndexStore.clear(removeDiskCache: false)
        globalLocalSearchCompleted = false
        globalLocalSearchProgress = 0.02
        globalLocalSearchScannedCount = 0
        let targetURL = targetLocalPaneForGlobalSearch()?.directoryURL.standardizedFileURL
        startWholeMacLocalIndex(priorityRoot: targetURL?.path, resume: false)
    }

    func resumeLocalSearchIndex() {
        userStoppedLocalIndex = false
        localIndexPaused = false
        let targetURL = targetLocalPaneForGlobalSearch()?.directoryURL.standardizedFileURL
        startWholeMacLocalIndex(priorityRoot: targetURL?.path, resume: true)
    }

    private func startWholeMacLocalIndex(priorityRoot: String?, resume: Bool, isSilentRefresh: Bool = false) {
        if isBuildingLocalIndex { return }
        let showHidden = settings.showHiddenLocalFiles
        if !isSilentRefresh {
            if !resume || !localSearchIndexStore.matchesShowHidden(showHidden) {
                if !resume {
                    localSearchIndexStore.clear()
                } else if localSearchIndexStore.hasPartialIndex && !localSearchIndexStore.matchesShowHidden(showHidden) {
                    localSearchIndexStore.clear()
                }
            }
            if localSearchIndexStore.isCompleted && localSearchIndexStore.matchesShowHidden(showHidden) {
                globalLocalSearchCompleted = true
                globalLocalSearchProgress = 1.0
                globalLocalSearchScannedCount = localSearchIndexStore.entryCount
                localIndexPaused = false
                return
            }
        }

        let flag = CancelFlag()
        localIndexCancelFlag = flag
        if !isSilentRefresh {
            isBuildingLocalIndex = true
            localIndexPaused = false
            globalLocalSearchCompleted = false
            if globalLocalSearchProgress < 0.02 {
                globalLocalSearchProgress = 0.02
            }
        }
        let store = localSearchIndexStore
        var lastResearchTime = CFAbsoluteTimeGetCurrent()

        localIndexTask = Task { [weak self] in
            let report: @Sendable (LocalCrawlProgress) -> Void = { [weak self] prog in
                Task { @MainActor in
                    guard let self, !flag.isCancelled else { return }
                    if isSilentRefresh {
                        if prog.isCompleted {
                            self.globalLocalSearchScannedCount = prog.scannedCount
                            self.globalLocalSearchCompleted = true
                            self.globalLocalSearchProgress = 1.0
                            if !self.globalLocalSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                self.runInstantLocalSearchOnly()
                            }
                        }
                        return
                    }
                    self.latestLocalCrawlProgress = prog
                    if !self.showLocalGlobalSearch && !prog.isCompleted {
                        return
                    }
                    self.localIndexPhase = prog.phase
                    self.globalLocalSearchScannedCount = prog.scannedCount
                    self.globalLocalSearchProgress = prog.progress
                    self.localIndexCurrentPath = prog.currentPath
                    if prog.isCompleted {
                        self.globalLocalSearchCompleted = true
                        self.isBuildingLocalIndex = false
                        self.localIndexPaused = false
                        self.localIndexPhase = 0
                        self.localIndexCurrentPath = ""
                        if !self.globalLocalSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            self.runInstantLocalSearchOnly()
                        }
                    } else {
                        let now = CFAbsoluteTimeGetCurrent()
                        if self.showLocalGlobalSearch &&
                            now - lastResearchTime >= 1.2 &&
                            !self.globalLocalSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            lastResearchTime = now
                            self.runInstantLocalSearchOnly()
                        }
                    }
                }
            }

            await Task.detached(priority: .utility) {
                store.buildWholeMacIndex(
                    priorityRoot: priorityRoot,
                    showHidden: showHidden,
                    resume: resume,
                    isSilentRefresh: isSilentRefresh,
                    isCancelled: { flag.isCancelled },
                    onProgress: report
                )
            }.value

            guard let self else { return }
            if !isSilentRefresh {
                if flag.isCancelled {
                    self.isBuildingLocalIndex = false
                    self.localIndexPhase = 0
                    self.localIndexCurrentPath = ""
                    self.localIndexPaused = !store.isCompleted && store.hasPartialIndex
                } else if !store.isCompleted {
                    self.isBuildingLocalIndex = false
                    self.localIndexPhase = 0
                    self.localIndexCurrentPath = ""
                    self.localIndexPaused = store.hasPartialIndex
                }
            }
            self.localIndexTask = nil
        }
    }

    func triggerGlobalLocalSearch(forceRebuildCache: Bool = false) {
        if forceRebuildCache {
            rebuildLocalSearchIndex()
        }
        guard let targetPane = targetLocalPaneForGlobalSearch() else { return }
        globalLocalTargetPaneID = targetPane.id
        let query = globalLocalSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !query.isEmpty else {
            globalLocalSearchTask?.cancel()
            globalLocalSearchTask = nil
            globalLocalSearchResults = []
            isSearchingGlobalLocal = false
            return
        }

        // Kick off whole-Mac background index only when the dedicated setting is enabled.
        if settings.autoBuildLocalSearchIndex &&
            !forceRebuildCache &&
            !isBuildingLocalIndex &&
            !userStoppedLocalIndex &&
            (!localSearchIndexStore.isCompleted || !localSearchIndexStore.matchesShowHidden(settings.showHiddenLocalFiles)) {
            startWholeMacLocalIndex(priorityRoot: targetPane.directoryURL.standardizedFileURL.path, resume: true)
        }

        globalLocalSearchTask?.cancel()
        globalLocalSearchTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(80))
            guard let self, !Task.isCancelled else { return }
            self.runInstantLocalSearchOnly()
        }
    }

    private func runInstantLocalSearchOnly() {
        guard let targetPane = targetLocalPaneForGlobalSearch() else { return }
        let query = globalLocalSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            globalLocalSearchResults = []
            isSearchingGlobalLocal = false
            return
        }
        let dirURL = targetPane.directoryURL.standardizedFileURL
        let basePath = dirURL.path == "/" ? "/" : dirURL.path + "/"
        let resolvedDirPath = dirURL.resolvingSymlinksInPath().path
        let resolvedBasePath = resolvedDirPath == "/" ? "/" : resolvedDirPath + "/"
        let showHidden = settings.showHiddenLocalFiles
        let store = localSearchIndexStore
        let sizeStore = localFolderSizeStore

        isSearchingGlobalLocal = true
        Task { [weak self] in
            let hits = await Task.detached(priority: .userInitiated) { () -> [LocalFileItem] in
                let rawHits = store.search(
                    query: query,
                    preferredRoot: dirURL.path,
                    showHidden: showHidden,
                    includeSpotlight: true,
                    limit: 250
                )
                return rawHits.map { h in
                    let url = URL(fileURLWithPath: h.path)
                    let vals = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey])
                    let isDir = vals?.isDirectory ?? h.isDirectory
                    let size = Int64(vals?.fileSize ?? 0)
                    let mdate = vals?.contentModificationDate
                    let cachedDirSize: Int64? = isDir
                        ? sizeStore.lookup(path: h.path, currentMtime: mdate)?.size
                        : nil
                    let displayParent: String
                    if h.inPreferredRoot {
                        if h.path.hasPrefix(basePath) {
                            let relFull = String(h.path.dropFirst(basePath.count))
                            let relParent = (relFull as NSString).deletingLastPathComponent
                            displayParent = (relParent == "." || relParent.isEmpty) ? "" : relParent
                        } else if h.path.hasPrefix(resolvedBasePath) {
                            let relFull = String(h.path.dropFirst(resolvedBasePath.count))
                            let relParent = (relFull as NSString).deletingLastPathComponent
                            displayParent = (relParent == "." || relParent.isEmpty) ? "" : relParent
                        } else {
                            displayParent = ""
                        }
                    } else {
                        displayParent = h.parentPath
                    }
                    return LocalFileItem(
                        url: url,
                        name: h.name,
                        isDirectory: isDir,
                        size: size,
                        calculatedSize: cachedDirSize,
                        modifiedAt: mdate,
                        relativePath: displayParent.isEmpty ? nil : displayParent,
                        isInCurrentFolder: h.inPreferredRoot
                    )
                }
            }.value

            guard let self else { return }
            let stillSameQuery = self.globalLocalSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines) == query
            guard stillSameQuery else { return }
            self.globalLocalSearchResults = hits
            self.isSearchingGlobalLocal = false
        }
    }

    func navigateLocalPane(id: UUID, to url: URL, selectFileURL: URL? = nil, recordHistory: Bool = true) {
        guard let idx = localPanes.firstIndex(where: { $0.id == id }) else { return }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else { return }
        let standardized = url.standardizedFileURL
        let previousURL = localPanes[idx].directoryURL
        if recordHistory && standardized != previousURL {
            localPanes[idx].backHistory.append(previousURL)
            if localPanes[idx].backHistory.count > 40 {
                localPanes[idx].backHistory.removeFirst(localPanes[idx].backHistory.count - 40)
            }
            localPanes[idx].forwardHistory.removeAll()
        }
        if standardized != previousURL {
            localPanes[idx].searchQuery = ""
        }
        localPanes[idx].directoryURL = standardized
        localPanes[idx].pathInput = standardized.path
        activeLocalPaneID = id
        focusedSide = .local
        refreshLocalPane(id: id)
        watchLocalPaneDirectory(id: id, url: standardized)
        if let selectFileURL {
            localPanes[idx].selectedIDs = [selectFileURL.path]
        }
        settings.recordRecentLocalDirectory(standardized.path)
        persistLocalPanes()
    }

    func navigateLocalPaneBack(id: UUID) {
        guard let idx = localPanes.firstIndex(where: { $0.id == id }),
              let prev = localPanes[idx].backHistory.popLast() else { return }
        let current = localPanes[idx].directoryURL
        localPanes[idx].forwardHistory.append(current)
        navigateLocalPane(id: id, to: prev, recordHistory: false)
    }

    func navigateLocalPaneForward(id: UUID) {
        guard let idx = localPanes.firstIndex(where: { $0.id == id }),
              let next = localPanes[idx].forwardHistory.popLast() else { return }
        let current = localPanes[idx].directoryURL
        localPanes[idx].backHistory.append(current)
        navigateLocalPane(id: id, to: next, recordHistory: false)
    }

    func submitLocalPathInput(id: UUID) {
        guard let idx = localPanes.firstIndex(where: { $0.id == id }) else { return }
        let raw = localPanes[idx].pathInput
        let currentURL = localPanes[idx].directoryURL
        if let resolved = AppSettings.resolvePathInput(raw, relativeTo: currentURL) {
            navigateLocalPane(id: id, to: resolved.directoryURL, selectFileURL: resolved.selectFileURL)
        } else {
            showToast(settings.tf("vm.pathNotFound", raw))
            localPanes[idx].pathInput = currentURL.path
        }
    }

    func chooseFolderForLocalPane(id: UUID) {
        guard let idx = localPanes.firstIndex(where: { $0.id == id }) else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = localPanes[idx].directoryURL
        panel.prompt = settings.t("vm.promptSwitchFolder")
        if panel.runModal() == .OK, let url = panel.url {
            navigateLocalPane(id: id, to: url)
        }
    }

    func presentNewLocalFolder(paneID: UUID) {
        activeLocalPaneID = paneID
        newLocalFolderPaneID = paneID
        newLocalFolderName = ""
        showNewLocalFolderAlert = true
    }

    func createLocalFolder() {
        let targetID = newLocalFolderPaneID ?? activeLocalPaneID
        guard let idx = localPanes.firstIndex(where: { $0.id == targetID }) ?? (localPanes.isEmpty ? nil : 0) else { return }
        let name = newLocalFolderName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        guard let targetURL = ListingParser.safeLocalDestination(baseDir: localPanes[idx].directoryURL, relativeName: name, isDirectory: true) else {
            showToast(settings.t("vm.invalidName"))
            return
        }
        do {
            try FileManager.default.createDirectory(at: targetURL, withIntermediateDirectories: false)
            localSearchIndexStore.upsertPath(targetURL.path, isDirectory: true)
            newLocalFolderName = ""
            refreshAllLocalPanes()
            if let refreshedIdx = localPanes.firstIndex(where: { $0.id == targetID }) {
                localPanes[refreshedIdx].selectedIDs = [targetURL.path]
            }
        } catch {
            showToast(settings.tf("vm.createFolderFailed", error.localizedDescription))
        }
    }

    func navigateLocalPaneUp(id: UUID) {
        guard let pane = localPanes.first(where: { $0.id == id }) else { return }
        let parent = pane.directoryURL.deletingLastPathComponent()
        if parent.path != pane.directoryURL.path {
            navigateLocalPane(id: id, to: parent)
        }
    }

    // MARK: - Shared Transfers & Logs Management

    func cancelTransfer(_ id: UUID) {
        for pane in remotePanes {
            if pane.cancelTransfer(id) { return }
        }
        updateTask(id) { $0.status = .cancelled; $0.bytesPerSecond = 0 }
        persistTransfers()
    }

    func retryTransfer(_ task: TransferTask) {
        let targetPane: RemotePaneSession?
        if let key = task.sourceServerKey,
           let matched = remotePanes.first(where: { $0.isConnected && $0.activeProfile?.snapshotServerKey == key }) {
            targetPane = matched
        } else if activeRemotePane.isConnected {
            targetPane = activeRemotePane
        } else {
            targetPane = remotePanes.first(where: \.isConnected)
        }
        guard let targetPane else {
            showToast(settings.t("vm.connectFirst"))
            return
        }
        targetPane.retryTransfer(task)
    }

    func clearCompletedTransfers() {
        transfers.removeAll { $0.status == .completed || $0.status == .skipped || $0.status == .cancelled }
        persistTransfers()
    }

    func clearAllTransfers() {
        transfers.removeAll { $0.status != .running && $0.status != .queued }
        persistTransfers()
    }

    func deleteTransfer(_ id: UUID) {
        if let task = transfers.first(where: { $0.id == id }),
           task.status == .running || task.status == .queued {
            cancelTransfer(id)
        }
        transfers.removeAll { $0.id == id }
        persistTransfers()
    }

    func clearLogs() {
        logSaveWorkItem?.cancel()
        logSaveWorkItem = nil
        logFlushTask?.cancel()
        logFlushTask = nil
        pendingLogs.removeAll()
        logs.removeAll()
        historyStore.clearLogs()
    }

    func deleteLog(_ id: UUID) {
        flushPendingLogs()
        logs.removeAll { $0.id == id }
        scheduleSaveLogs()
    }

    // MARK: - Internal Persistence & Feedback Helpers

    internal func insertTransfer(_ task: TransferTask) {
        transfers.insert(task, at: 0)
        if transfers.count > TransferHistoryStore.maxTransfers {
            transfers.removeLast(transfers.count - TransferHistoryStore.maxTransfers)
        }
        persistTransfers()
    }

    internal func persistTransfers() {
        historyStore.saveTransfers(transfers)
    }

    private func scheduleSaveLogs() {
        logSaveWorkItem?.cancel()
        logSaveWorkItem = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard let self, !Task.isCancelled else { return }
            self.historyStore.saveLogs(self.logs)
        }
    }

    private func flushPendingLogs() {
        logFlushTask?.cancel()
        logFlushTask = nil
        guard !pendingLogs.isEmpty else { return }
        logs.append(contentsOf: pendingLogs)
        pendingLogs.removeAll(keepingCapacity: true)
        if logs.count > TransferHistoryStore.maxLogs {
            logs.removeFirst(logs.count - TransferHistoryStore.maxLogs)
        }
    }

    internal func flushHistoryPersistence() {
        flushPendingLogs()
        logSaveWorkItem?.cancel()
        logSaveWorkItem = nil
        historyStore.saveTransfers(transfers)
        historyStore.saveLogs(logs)
    }

    func appendLog(_ direction: LogDirection, _ message: String) {
        pendingLogs.append(LogEntry(direction: direction, message: message))
        if pendingLogs.count >= 200 {
            flushPendingLogs()
            scheduleSaveLogs()
            return
        }
        if logFlushTask == nil {
            logFlushTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(60))
                guard let self, !Task.isCancelled else { return }
                self.flushPendingLogs()
                self.scheduleSaveLogs()
            }
        }
    }

    internal func updateTask(_ id: UUID, _ mutate: (inout TransferTask) -> Void) {
        if let idx = transfers.firstIndex(where: { $0.id == id }) {
            mutate(&transfers[idx])
        }
    }

    func showToast(_ message: String) {
        toastMessage = message
        Task {
            try? await Task.sleep(for: .seconds(3.5))
            if toastMessage == message {
                toastMessage = nil
            }
        }
    }
}
