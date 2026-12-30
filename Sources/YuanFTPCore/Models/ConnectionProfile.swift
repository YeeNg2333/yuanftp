import Foundation

public struct ConnectionProfile: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var group: String
    public var protocolType: ProtocolType
    public var host: String
    public var port: Int
    public var username: String
    public var isAnonymous: Bool
    public var initialPath: String
    public var preferredEncoding: RemoteEncodingOption
    public var ftpTransferMode: FTPTransferMode
    public var trustSelfSignedCert: Bool
    public var sshPrivateKeyPath: String
    // TFTP
    public var tftpBlockSize: Int
    public var tftpMode: TFTPMode
    // S3
    public var s3Endpoint: String
    public var s3Region: String
    public var s3Bucket: String
    public var s3UsePathStyle: Bool
    public var s3AccessKeyID: String
    // Runtime metadata
    public var lastConnectedAt: Date?

    public init(
        id: UUID = UUID(),
        name: String = "",
        group: String = "常用服务器",
        protocolType: ProtocolType = .ftp,
        host: String = "",
        port: Int? = nil,
        username: String = "",
        isAnonymous: Bool = false,
        initialPath: String = "/",
        preferredEncoding: RemoteEncodingOption = .auto,
        ftpTransferMode: FTPTransferMode = .auto,
        trustSelfSignedCert: Bool = true,
        sshPrivateKeyPath: String = "",
        tftpBlockSize: Int = 1468,
        tftpMode: TFTPMode = .octet,
        s3Endpoint: String = "",
        s3Region: String = "us-east-1",
        s3Bucket: String = "",
        s3UsePathStyle: Bool = true,
        s3AccessKeyID: String = "",
        lastConnectedAt: Date? = nil
    ) {
        self.id = id
        self.name = name
        self.group = group
        self.protocolType = protocolType
        self.host = host
        self.port = port ?? protocolType.defaultPort
        self.username = username
        self.isAnonymous = isAnonymous
        self.initialPath = initialPath.isEmpty ? "/" : initialPath
        self.preferredEncoding = preferredEncoding
        self.ftpTransferMode = ftpTransferMode
        self.trustSelfSignedCert = trustSelfSignedCert
        self.sshPrivateKeyPath = sshPrivateKeyPath
        self.tftpBlockSize = tftpBlockSize
        self.tftpMode = tftpMode
        self.s3Endpoint = s3Endpoint
        self.s3Region = s3Region
        self.s3Bucket = s3Bucket
        self.s3UsePathStyle = s3UsePathStyle
        self.s3AccessKeyID = s3AccessKeyID
        self.lastConnectedAt = lastConnectedAt
    }

    public var displayTitle: String {
        if !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return name
        }
        if protocolType == .s3 {
            let bucketPart = s3Bucket.isEmpty ? "S3" : s3Bucket
            return s3Endpoint.isEmpty ? bucketPart : "\(bucketPart) (\(endpointHost))"
        }
        return host.isEmpty ? "未命名连接" : "\(host):\(port)"
    }

    public var endpointHost: String {
        if protocolType == .s3 {
            if let url = URL(string: s3Endpoint), let h = url.host, !h.isEmpty {
                return h
            }
            return host.isEmpty ? "s3.\(s3Region).amazonaws.com" : host
        }
        return host
    }

    public var effectiveUsername: String {
        if isAnonymous && protocolType.isFTPFamily {
            return "anonymous"
        }
        if protocolType == .s3 {
            return s3AccessKeyID
        }
        return username
    }

    /// Unique key identifying this server + user for directory update snapshots.
    public var snapshotServerKey: String {
        if protocolType == .s3 {
            let ep = s3Endpoint.isEmpty ? "aws-\(s3Region)" : s3Endpoint.lowercased()
            return "s3://\(s3AccessKeyID)@\(ep)/\(s3Bucket)"
        }
        return "\(protocolType.rawValue)://\(effectiveUsername.lowercased())@\(host.lowercased()):\(port)"
    }
}
