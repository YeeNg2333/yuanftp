import Foundation

public enum TransferDirection: String, Codable, Sendable {
    case download
    case upload

    public var label: String {
        switch self {
        case .download: return L10n.t("dir.download")
        case .upload: return L10n.t("dir.upload")
        }
    }

    public var iconName: String {
        switch self {
        case .download: return "arrow.down.circle.fill"
        case .upload: return "arrow.up.circle.fill"
        }
    }
}

public enum TransferConflictPolicy: String, CaseIterable, Codable, Identifiable, Sendable {
    case overwrite
    case resume
    case skip
    case overwriteIfNewer

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .overwrite: return L10n.t("conflict.overwrite")
        case .resume: return L10n.t("conflict.resume")
        case .skip: return L10n.t("conflict.skip")
        case .overwriteIfNewer: return L10n.t("conflict.newer")
        }
    }
}

public enum TransferStatus: String, Codable, Sendable {
    case queued
    case running
    case paused
    case completed
    case skipped
    case failed
    case cancelled

    public var displayName: String {
        switch self {
        case .queued: return L10n.t("status.queued")
        case .running: return L10n.t("status.running")
        case .paused: return L10n.t("status.paused")
        case .completed: return L10n.t("status.completed")
        case .skipped: return L10n.t("status.skipped")
        case .failed: return L10n.t("status.failed")
        case .cancelled: return L10n.t("status.cancelled")
        }
    }
}

public struct TransferTask: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var direction: TransferDirection
    public var fileName: String
    public var localURL: URL
    public var remotePath: String
    public var rawRemoteNameBytes: Data?
    public var remoteModifiedAt: Date?
    public var totalBytes: Int64
    public var transferredBytes: Int64
    public var bytesPerSecond: Double
    public var status: TransferStatus
    public var conflictPolicy: TransferConflictPolicy
    public var errorMessage: String?
    public var note: String?
    public var isVerifiedUpload: Bool
    public var endpointCount: Int
    public var sourceServerKey: String?
    public var createdAt: Date
    public var completedAt: Date?

    public init(
        id: UUID = UUID(),
        direction: TransferDirection,
        fileName: String,
        localURL: URL,
        remotePath: String,
        rawRemoteNameBytes: Data? = nil,
        remoteModifiedAt: Date? = nil,
        totalBytes: Int64 = 0,
        transferredBytes: Int64 = 0,
        bytesPerSecond: Double = 0,
        status: TransferStatus = .queued,
        conflictPolicy: TransferConflictPolicy = .overwrite,
        errorMessage: String? = nil,
        note: String? = nil,
        isVerifiedUpload: Bool = false,
        endpointCount: Int = 1,
        sourceServerKey: String? = nil,
        createdAt: Date = Date(),
        completedAt: Date? = nil
    ) {
        self.id = id
        self.direction = direction
        self.fileName = fileName
        self.localURL = localURL
        self.remotePath = remotePath
        self.rawRemoteNameBytes = rawRemoteNameBytes
        self.remoteModifiedAt = remoteModifiedAt
        self.totalBytes = totalBytes
        self.transferredBytes = transferredBytes
        self.bytesPerSecond = bytesPerSecond
        self.status = status
        self.conflictPolicy = conflictPolicy
        self.errorMessage = errorMessage
        self.note = note
        self.isVerifiedUpload = isVerifiedUpload
        self.endpointCount = max(1, endpointCount)
        self.sourceServerKey = sourceServerKey
        self.createdAt = createdAt
        self.completedAt = completedAt
    }

    public var progress: Double {
        guard totalBytes > 0 else {
            return status == .completed ? 1.0 : 0.0
        }
        return min(1.0, max(0.0, Double(transferredBytes) / Double(totalBytes)))
    }

    public var formattedSpeed: String {
        guard bytesPerSecond > 1 else { return "--" }
        return "\(ByteSizeFormatter.format(Int64(bytesPerSecond)))/s"
    }
}
