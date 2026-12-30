import Foundation

public enum ProtocolType: String, CaseIterable, Codable, Identifiable, Sendable {
    case ftp
    case ftpsExplicit
    case ftpsImplicit
    case sftp
    case tftp
    case s3

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .ftp: return L10n.t("proto.ftp")
        case .ftpsExplicit: return L10n.t("proto.ftpsExplicit")
        case .ftpsImplicit: return L10n.t("proto.ftpsImplicit")
        case .sftp: return L10n.t("proto.sftp")
        case .tftp: return L10n.t("proto.tftp")
        case .s3: return L10n.t("proto.s3")
        }
    }

    public var shortName: String {
        switch self {
        case .ftp: return "FTP"
        case .ftpsExplicit: return "FTPS"
        case .ftpsImplicit: return "FTPS"
        case .sftp: return "SFTP"
        case .tftp: return "TFTP"
        case .s3: return "S3"
        }
    }

    public var defaultPort: Int {
        switch self {
        case .ftp, .ftpsExplicit: return 21
        case .ftpsImplicit: return 990
        case .sftp: return 22
        case .tftp: return 69
        case .s3: return 443
        }
    }

    public var iconName: String {
        switch self {
        case .ftp: return "server.rack"
        case .ftpsExplicit, .ftpsImplicit: return "lock.shield"
        case .sftp: return "terminal"
        case .tftp: return "network"
        case .s3: return "externaldrive.connected.to.line.below"
        }
    }

    public var isFTPFamily: Bool {
        self == .ftp || self == .ftpsExplicit || self == .ftpsImplicit
    }

    public var supportsDirectoryListing: Bool {
        self != .tftp
    }
}

public enum FTPTransferMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case auto
    case passiveOnly
    case activeOnly

    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .auto: return L10n.t("ftpmode.auto")
        case .passiveOnly: return L10n.t("ftpmode.passive")
        case .activeOnly: return L10n.t("ftpmode.active")
        }
    }
}

public enum TFTPMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case octet
    case netascii

    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .octet: return L10n.t("tftpmode.octet")
        case .netascii: return L10n.t("tftpmode.netascii")
        }
    }
}

public enum RemoteEncodingOption: String, CaseIterable, Codable, Identifiable, Sendable {
    case auto
    case utf8
    case gb18030
    case big5
    case shiftJIS
    case eucKR
    case windows1252
    case isoLatin1

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .auto: return L10n.t("enc.auto")
        case .utf8: return "UTF-8"
        case .gb18030: return "GB18030 / GBK"
        case .big5: return "Big5"
        case .shiftJIS: return "Shift-JIS"
        case .eucKR: return "EUC-KR"
        case .windows1252: return "Windows-1252"
        case .isoLatin1: return "ISO-8859-1"
        }
    }

    public var shortLabel: String {
        switch self {
        case .auto: return L10n.t("enc.autoShort")
        case .utf8: return "UTF-8"
        case .gb18030: return "GBK"
        case .big5: return "Big5"
        case .shiftJIS: return "Shift-JIS"
        case .eucKR: return "EUC-KR"
        case .windows1252: return "Win-1252"
        case .isoLatin1: return "Latin-1"
        }
    }

    public var stringEncoding: String.Encoding {
        switch self {
        case .auto, .utf8:
            return .utf8
        case .gb18030:
            let cfEnc = CFStringEncodings.GB_18030_2000
            return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(cfEnc.rawValue)))
        case .big5:
            let cfEnc = CFStringEncodings.big5_HKSCS_1999
            return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(cfEnc.rawValue)))
        case .shiftJIS:
            return .shiftJIS
        case .eucKR:
            let cfEnc = CFStringEncodings.EUC_KR
            return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(cfEnc.rawValue)))
        case .windows1252:
            return .windowsCP1252
        case .isoLatin1:
            return .isoLatin1
        }
    }
}
