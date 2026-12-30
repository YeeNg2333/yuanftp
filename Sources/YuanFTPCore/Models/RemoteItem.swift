import Foundation

public enum ByteSizeFormatter {
    private static let lock = NSLock()
    private static let formatter: ByteCountFormatter = {
        let f = ByteCountFormatter()
        f.countStyle = .file
        return f
    }()

    public static func format(_ bytes: Int64) -> String {
        lock.lock()
        defer { lock.unlock() }
        return formatter.string(fromByteCount: bytes)
    }
}

public enum FileSortField: String, CaseIterable, Codable, Hashable, Sendable {
    case defaultOrder
    case name
    case size
    case modified
}

public enum ItemChangeStatus: String, Codable, Sendable {
    case none
    case added
    case modified
}

public enum ListingFormat: String, Codable, Sendable {
    case mlsd = "MLSD"
    case unix = "Unix ls -l"
    case windowsDOS = "Windows IIS/DOS"
    case huaweiVRP = "VRP / 设备"
    case eplf = "EPLF"
    case sftp = "SFTP"
    case s3 = "S3 ListObjectsV2"
    case unknown = "unknown"

    public var localizedName: String {
        self == .unknown ? L10n.t("common.unknown") : rawValue
    }
}

public struct RemoteItem: Identifiable, Hashable, Sendable {
    public static func makeDisambiguatedID(path: String, name: String, rawNameBytes: Data) -> String {
        if rawNameBytes.isEmpty || rawNameBytes == Data(name.utf8) {
            return path
        }
        return "\(path)#\(rawNameBytes.base64EncodedString())"
    }

    public var id: String {
        Self.makeDisambiguatedID(path: path, name: name, rawNameBytes: rawNameBytes)
    }
    public var name: String
    /// Original raw bytes from FTP server listing so CWD/RETR/SIZE/MDTM work losslessly on GBK/legacy servers.
    public var rawNameBytes: Data
    public var path: String
    public var isDirectory: Bool
    public var isSymlink: Bool
    public var symlinkTarget: String?
    public var size: Int64
    public var calculatedSize: Int64?
    public var isCalculatingSize: Bool
    public var modifiedAt: Date?
    public var permissions: String?
    public var owner: String?
    public var changeStatus: ItemChangeStatus
    public var previousSize: Int64?
    public var previousModifiedAt: Date?
    public var childUpdateCount: Int

    public init(
        name: String,
        rawNameBytes: Data? = nil,
        path: String,
        isDirectory: Bool,
        isSymlink: Bool = false,
        symlinkTarget: String? = nil,
        size: Int64 = 0,
        calculatedSize: Int64? = nil,
        isCalculatingSize: Bool = false,
        modifiedAt: Date? = nil,
        permissions: String? = nil,
        owner: String? = nil,
        changeStatus: ItemChangeStatus = .none,
        previousSize: Int64? = nil,
        previousModifiedAt: Date? = nil,
        childUpdateCount: Int = 0
    ) {
        let normalized = name.precomposedStringWithCanonicalMapping
        self.name = normalized
        self.rawNameBytes = rawNameBytes ?? normalized.data(using: .utf8) ?? Data()
        self.path = path
        self.isDirectory = isDirectory
        self.isSymlink = isSymlink
        self.symlinkTarget = symlinkTarget
        self.size = size
        self.calculatedSize = calculatedSize
        self.isCalculatingSize = isCalculatingSize
        self.modifiedAt = modifiedAt
        self.permissions = permissions
        self.owner = owner
        self.changeStatus = changeStatus
        self.previousSize = previousSize
        self.previousModifiedAt = previousModifiedAt
        self.childUpdateCount = childUpdateCount
    }

    public var sortableSize: Int64 {
        isDirectory ? (calculatedSize ?? -1) : size
    }

    public var formattedSize: String {
        if isDirectory {
            if let s = calculatedSize {
                return ByteSizeFormatter.format(s)
            }
            return isCalculatingSize ? "..." : "--"
        }
        return ByteSizeFormatter.format(size)
    }

    public var fileExtension: String {
        (name as NSString).pathExtension.lowercased()
    }

    public var sortableModifiedTime: TimeInterval {
        modifiedAt?.timeIntervalSince1970 ?? -1
    }

    public static func sortRemoteItems(_ items: [RemoteItem], field: FileSortField, ascending: Bool) -> [RemoteItem] {
        items.sorted { lhs, rhs in
            switch field {
            case .defaultOrder:
                if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
                let cmp = lhs.name.localizedStandardCompare(rhs.name)
                if cmp == .orderedSame { return lhs.id < rhs.id }
                return cmp == .orderedAscending
            case .name:
                let cmp = lhs.name.localizedStandardCompare(rhs.name)
                if cmp == .orderedSame { return lhs.id < rhs.id }
                return ascending ? (cmp == .orderedAscending) : (cmp == .orderedDescending)
            case .size:
                if lhs.sortableSize != rhs.sortableSize {
                    return ascending ? (lhs.sortableSize < rhs.sortableSize) : (lhs.sortableSize > rhs.sortableSize)
                }
                let cmp = lhs.name.localizedStandardCompare(rhs.name)
                if cmp == .orderedSame { return lhs.id < rhs.id }
                return cmp == .orderedAscending
            case .modified:
                if lhs.sortableModifiedTime != rhs.sortableModifiedTime {
                    return ascending ? (lhs.sortableModifiedTime < rhs.sortableModifiedTime) : (lhs.sortableModifiedTime > rhs.sortableModifiedTime)
                }
                let cmp = lhs.name.localizedStandardCompare(rhs.name)
                if cmp == .orderedSame { return lhs.id < rhs.id }
                return cmp == .orderedAscending
            }
        }
    }
}

public struct ServerDiagnostics: Hashable, Sendable {
    public var detectedEncoding: RemoteEncodingOption
    public var activeEncoding: RemoteEncodingOption
    public var isEncodingTentativeASCII: Bool
    public var detectedFormat: ListingFormat
    public var serverTimezoneOffsetSeconds: Int?
    public var timezoneNote: String
    public var serverBanner: String
    public var supportsMLSD: Bool
    public var supportsUTF8: Bool
    public var supportsMDTM: Bool
    public var supportsSIZE: Bool
    public var supportsREST: Bool
    public var activeDataMode: String

    public init(
        detectedEncoding: RemoteEncodingOption = .utf8,
        activeEncoding: RemoteEncodingOption = .utf8,
        isEncodingTentativeASCII: Bool = true,
        detectedFormat: ListingFormat = .unknown,
        serverTimezoneOffsetSeconds: Int? = nil,
        timezoneNote: String = L10n.t("common.localTZ"),
        serverBanner: String = "",
        supportsMLSD: Bool = false,
        supportsUTF8: Bool = false,
        supportsMDTM: Bool = false,
        supportsSIZE: Bool = false,
        supportsREST: Bool = false,
        activeDataMode: String = ""
    ) {
        self.detectedEncoding = detectedEncoding
        self.activeEncoding = activeEncoding
        self.isEncodingTentativeASCII = isEncodingTentativeASCII
        self.detectedFormat = detectedFormat
        self.serverTimezoneOffsetSeconds = serverTimezoneOffsetSeconds
        self.timezoneNote = timezoneNote
        self.serverBanner = serverBanner
        self.supportsMLSD = supportsMLSD
        self.supportsUTF8 = supportsUTF8
        self.supportsMDTM = supportsMDTM
        self.supportsSIZE = supportsSIZE
        self.supportsREST = supportsREST
        self.activeDataMode = activeDataMode
    }

    public static func timezoneLabel(offsetSeconds: Int?) -> String {
        guard let offset = offsetSeconds else {
            return L10n.t("common.localTZ")
        }
        let hours = Double(offset) / 3600.0
        if abs(hours.rounded() - hours) < 0.01 {
            let h = Int(hours.rounded())
            return h >= 0 ? "UTC+\(h)" : "UTC\(h)"
        }
        let sign = offset >= 0 ? "+" : "-"
        let absSec = abs(offset)
        return String(format: "UTC%@%d:%02d", sign, absSec / 3600, (absSec % 3600) / 60)
    }
}

public struct DirectoryListingResult: Sendable {
    public var path: String
    public var items: [RemoteItem]
    public var diagnostics: ServerDiagnostics
    public var rawListingSample: String

    public init(path: String, items: [RemoteItem], diagnostics: ServerDiagnostics, rawListingSample: String = "") {
        self.path = path
        self.items = items
        self.diagnostics = diagnostics
        self.rawListingSample = rawListingSample
    }
}
