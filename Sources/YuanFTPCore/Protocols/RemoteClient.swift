import Foundation

public typealias ProgressCallback = @Sendable (Int64, Int64) -> Void
public typealias LogCallback = @Sendable (LogDirection, String) -> Void

public struct UploadOutcome: Sendable {
    public var remotePath: String
    public var bytesSent: Int64
    public var verifiedByServer: Bool
    public var verificationNote: String

    public init(remotePath: String, bytesSent: Int64, verifiedByServer: Bool, verificationNote: String) {
        self.remotePath = remotePath
        self.bytesSent = bytesSent
        self.verifiedByServer = verifiedByServer
        self.verificationNote = verificationNote
    }
}

public struct RemoteIndexProbeOutcome: Sendable {
    public let workers: [any RemoteClient]
    public let mode: RemoteIndexConcurrencyMode
    public let requestedWorkers: Int
    public let effectiveWorkers: Int
    public let serverLimited: Bool
    public let usesSharedSingleChannel: Bool

    public init(
        workers: [any RemoteClient],
        mode: RemoteIndexConcurrencyMode,
        requestedWorkers: Int,
        effectiveWorkers: Int,
        serverLimited: Bool,
        usesSharedSingleChannel: Bool
    ) {
        self.workers = workers
        self.mode = mode
        self.requestedWorkers = requestedWorkers
        self.effectiveWorkers = effectiveWorkers
        self.serverLimited = serverLimited
        self.usesSharedSingleChannel = usesSharedSingleChannel
    }
}

/// Probes and builds an adaptive remote indexing worker pool respecting server concurrency limits.
/// Stops immediately at the first rejection/timeout so strict servers are never hammered.
public enum RemoteIndexWorkerPoolProber {
    public static func acquireWorkers(
        mode: RemoteIndexConcurrencyMode,
        manualCount: Int,
        workerProfile: ConnectionProfile,
        secret: String,
        seed: RemoteWorkerSeed?,
        baseTimeoutSeconds: Int,
        isCancelled: (@Sendable () async -> Bool)? = nil,
        onWorkerConnected: (@Sendable ([any RemoteClient]) async -> Void)? = nil
    ) async -> RemoteIndexProbeOutcome {
        let requested = (mode == .autoMaximize)
            ? AppSettings.autoMaximizeWorkerCeiling
            : max(1, min(AppSettings.maxManualIndexConcurrency, manualCount))

        var connected: [any RemoteClient] = []
        var rejectedByServer = false

        func shouldAbort() async -> Bool {
            if Task.isCancelled { return true }
            if let isCancelled { return await isCancelled() }
            return false
        }

        for idx in 0..<requested {
            if await shouldAbort() {
                for w in connected { await w.disconnect() }
                return RemoteIndexProbeOutcome(
                    workers: [],
                    mode: mode,
                    requestedWorkers: requested,
                    effectiveWorkers: 0,
                    serverLimited: false,
                    usesSharedSingleChannel: false
                )
            }
            if idx > 0 {
                try? await Task.sleep(for: .milliseconds(25))
                if await shouldAbort() {
                    for w in connected { await w.disconnect() }
                    return RemoteIndexProbeOutcome(
                        workers: [],
                        mode: mode,
                        requestedWorkers: requested,
                        effectiveWorkers: 0,
                        serverLimited: false,
                        usesSharedSingleChannel: false
                    )
                }
            }

            let probeTimeout = connected.isEmpty
                ? min(max(3, baseTimeoutSeconds), 8)
                : min(max(2, baseTimeoutSeconds), 4)
            let candidate = RemoteClientFactory.makeClient(profile: workerProfile, timeoutSeconds: probeTimeout)
            do {
                _ = try await candidate.connectAsWorker(secret: secret, seed: seed) { _, _ in }
                if await shouldAbort() {
                    await candidate.disconnect()
                    for w in connected { await w.disconnect() }
                    return RemoteIndexProbeOutcome(
                        workers: [],
                        mode: mode,
                        requestedWorkers: requested,
                        effectiveWorkers: 0,
                        serverLimited: false,
                        usesSharedSingleChannel: false
                    )
                }
                connected.append(candidate)
                if let onWorkerConnected {
                    await onWorkerConnected(connected)
                }
            } catch {
                await candidate.disconnect()
                rejectedByServer = true
                break
            }
        }

        let usesShared = connected.isEmpty
        return RemoteIndexProbeOutcome(
            workers: connected,
            mode: mode,
            requestedWorkers: requested,
            effectiveWorkers: usesShared ? 1 : connected.count,
            serverLimited: rejectedByServer,
            usesSharedSingleChannel: usesShared
        )
    }
}

public struct RemoteWorkerSeed: Sendable {
    public let diagnostics: ServerDiagnostics
    public let activeEncoding: RemoteEncodingOption
    public let timezoneOffsetSeconds: Int?
    public let epsvUnsupported: Bool
    public let mlsdUnsupported: Bool
    public let directMLSDPathUnsupported: Bool

    public init(
        diagnostics: ServerDiagnostics,
        activeEncoding: RemoteEncodingOption,
        timezoneOffsetSeconds: Int? = nil,
        epsvUnsupported: Bool = false,
        mlsdUnsupported: Bool = false,
        directMLSDPathUnsupported: Bool = false
    ) {
        self.diagnostics = diagnostics
        self.activeEncoding = activeEncoding
        self.timezoneOffsetSeconds = timezoneOffsetSeconds
        self.epsvUnsupported = epsvUnsupported
        self.mlsdUnsupported = mlsdUnsupported
        self.directMLSDPathUnsupported = directMLSDPathUnsupported
    }
}

public protocol RemoteClient: Sendable {
    var profile: ConnectionProfile { get async }
    var currentPath: String { get async }
    var diagnostics: ServerDiagnostics { get async }

    func connect(secret: String, log: @escaping LogCallback) async throws -> String
    func exportWorkerSeed() async -> RemoteWorkerSeed?
    func connectAsWorker(secret: String, seed: RemoteWorkerSeed?, log: @escaping LogCallback) async throws -> String
    func disconnect() async

    func listDirectory(
        path: String,
        encodingOverride: RemoteEncodingOption,
        log: @escaping LogCallback
    ) async throws -> DirectoryListingResult

    func listDirectoryForIndex(
        path: String,
        encodingOverride: RemoteEncodingOption,
        log: @escaping LogCallback
    ) async throws -> DirectoryListingResult

    func listDirectoryForSharedIndex(
        path: String,
        encodingOverride: RemoteEncodingOption,
        log: @escaping LogCallback
    ) async throws -> DirectoryListingResult

    func downloadFile(
        item: RemoteItem,
        to localURL: URL,
        resumeOffset: Int64,
        progress: @escaping ProgressCallback,
        log: @escaping LogCallback
    ) async throws -> Int64

    func downloadRange(
        item: RemoteItem,
        startOffset: Int64,
        length: Int64,
        to localFileURL: URL,
        writeOffset: Int64,
        progress: @escaping @Sendable (Int64) -> Void,
        log: @escaping LogCallback
    ) async throws -> Int64

    func uploadFile(
        from localURL: URL,
        toRemotePath remotePath: String,
        resumeOffset: Int64,
        progress: @escaping ProgressCallback,
        log: @escaping LogCallback
    ) async throws -> UploadOutcome

    func createDirectory(path: String, log: @escaping LogCallback) async throws
    func deleteItem(item: RemoteItem, log: @escaping LogCallback) async throws
    func renameItem(item: RemoteItem, toNewPath newPath: String, log: @escaping LogCallback) async throws
    func sendRawCommand(_ command: String, log: @escaping LogCallback) async throws -> String
}

public extension RemoteClient {
    func exportWorkerSeed() async -> RemoteWorkerSeed? { nil }

    func connectAsWorker(secret: String, seed: RemoteWorkerSeed?, log: @escaping LogCallback) async throws -> String {
        try await connect(secret: secret, log: log)
    }

    func listDirectoryForIndex(
        path: String,
        encodingOverride: RemoteEncodingOption,
        log: @escaping LogCallback
    ) async throws -> DirectoryListingResult {
        try await listDirectory(path: path, encodingOverride: encodingOverride, log: log)
    }

    func listDirectoryForSharedIndex(
        path: String,
        encodingOverride: RemoteEncodingOption,
        log: @escaping LogCallback
    ) async throws -> DirectoryListingResult {
        try await listDirectoryForIndex(path: path, encodingOverride: encodingOverride, log: log)
    }

    func downloadRange(
        item: RemoteItem,
        startOffset: Int64,
        length: Int64,
        to localFileURL: URL,
        writeOffset: Int64,
        progress: @escaping @Sendable (Int64) -> Void,
        log: @escaping LogCallback
    ) async throws -> Int64 {
        throw YuanFTPError.notSupported("当前协议不支持分段多端点下载")
    }
}

public final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    public init() {}

    public func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }

    public var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }
}

private final class GracefulCancelBox: @unchecked Sendable {
    private let lock = NSLock()
    private var finished = false
    private let flag: CancelFlag
    private let graceMs: Int

    init(flag: CancelFlag, graceMs: Int) {
        self.flag = flag
        self.graceMs = graceMs
    }

    func markFinished() {
        lock.lock()
        finished = true
        lock.unlock()
    }

    func requestCancel() {
        if graceMs <= 0 {
            flag.cancel()
            return
        }
        let delay = graceMs
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + .milliseconds(delay)) { [self] in
            lock.lock()
            let shouldCancel = !finished
            lock.unlock()
            if shouldCancel {
                flag.cancel()
            }
        }
    }
}

public func runCancellableBlocking<T: Sendable>(
    on queue: DispatchQueue,
    graceMsBeforeCancel: Int = 0,
    _ work: @escaping @Sendable (CancelFlag) throws -> T
) async throws -> T {
    let flag = CancelFlag()
    let grace = GracefulCancelBox(flag: flag, graceMs: graceMsBeforeCancel)
    return try await withTaskCancellationHandler {
        try await withCheckedThrowingContinuation { cont in
            queue.async {
                defer { grace.markFinished() }
                do {
                    cont.resume(returning: try work(flag))
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
    } onCancel: {
        grace.requestCancel()
    }
}

public enum RemoteClientFactory {
    public static func makeClient(profile: ConnectionProfile, timeoutSeconds: Int = 15) -> any RemoteClient {
        switch profile.protocolType {
        case .ftp, .ftpsExplicit, .ftpsImplicit:
            return FTPClientEngine(profile: profile, timeoutSeconds: timeoutSeconds)
        case .sftp:
            return SFTPClientEngine(profile: profile, timeoutSeconds: timeoutSeconds)
        case .tftp:
            return TFTPClientEngine(profile: profile, timeoutSeconds: max(2, min(10, timeoutSeconds / 3)))
        case .s3:
            return S3ClientEngine(profile: profile, timeoutSeconds: timeoutSeconds)
        }
    }
}
