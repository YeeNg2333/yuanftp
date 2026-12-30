import Foundation

public enum LogDirection: String, Codable, Sendable {
    case sent
    case received
    case info
    case error
}

public struct LogEntry: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public let timestamp: Date
    public let direction: LogDirection
    public let message: String

    public init(id: UUID = UUID(), timestamp: Date = Date(), direction: LogDirection, message: String) {
        self.id = id
        self.timestamp = timestamp
        self.direction = direction
        self.message = message
    }
}

public enum YuanFTPError: LocalizedError, Sendable {
    case connectionFailed(String)
    case authenticationFailed(String)
    case protocolError(Int?, String)
    case tlsError(String)
    case timeout(String)
    case ioError(String)
    case notSupported(String)
    case cancelled
    case invalidInput(String)

    public var errorDescription: String? {
        switch self {
        case .connectionFailed(let msg): return "连接失败：\(msg)"
        case .authenticationFailed(let msg): return "认证失败：\(msg)"
        case .protocolError(let code, let msg):
            if let code { return "服务器返回 \(code)：\(msg)" }
            return "协议错误：\(msg)"
        case .tlsError(let msg): return "TLS 安全连接错误：\(msg)"
        case .timeout(let msg): return "操作超时：\(msg)"
        case .ioError(let msg): return "读写错误：\(msg)"
        case .notSupported(let msg): return "当前协议不支持：\(msg)"
        case .cancelled: return "操作已取消"
        case .invalidInput(let msg): return "参数无效：\(msg)"
        }
    }
}
