import Foundation
import CShim

public actor SFTPClientEngine: RemoteClient {
    public let profile: ConnectionProfile
    public private(set) var currentPath: String = "/"
    public private(set) var diagnostics = ServerDiagnostics(
        detectedEncoding: .utf8,
        activeEncoding: .utf8,
        isEncodingTentativeASCII: false,
        detectedFormat: .sftp,
        timezoneNote: "UTC → 本机时区",
        supportsUTF8: true
    )

    private struct SendablePointer: @unchecked Sendable {
        let raw: OpaquePointer
    }

    private static let libssh2InitOnce: Void = {
        _ = libssh2_init(0)
    }()

    private let timeoutMs: Int32
    private let queue = DispatchQueue(label: "com.yuanftp.sftp.io", qos: .userInitiated)
    private var sockFD: Int32 = -1
    private var session: OpaquePointer?
    private var sftp: OpaquePointer?
    private var isConnected = false
    private var lastSecret: String = ""
    private var hasEverConnected = false
    private var userDisconnected = false

    public init(profile: ConnectionProfile, timeoutSeconds: Int = 15) {
        self.profile = profile
        self.timeoutMs = Int32(max(5, timeoutSeconds) * 1000)
    }

    public func connect(secret: String, log: @escaping LogCallback) async throws -> String {
        userDisconnected = false
        await closeSessionInternal()
        let host = profile.host
        let port = profile.port
        let user = profile.username
        let keyPath = profile.sshPrivateKeyPath
        let timeout = self.timeoutMs

        let result: (fd: Int32, sess: SendablePointer, sftpPtr: SendablePointer, home: String, banner: String) =
            try await runOnQueue { _ in
                _ = Self.libssh2InitOnce
                var ipBuf = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
                let fd = host.withCString { cHost in
                    yuan_tcp_connect(cHost, UInt16(clamping: port), timeout, &ipBuf, ipBuf.count)
                }
                if fd < 0 {
                    throw YuanFTPError.connectionFailed("无法连接 SSH \(host):\(port)")
                }
                // libssh2 works cleanly on blocking sockets with SO_RCVTIMEO / SO_SNDTIMEO.
                yuan_set_nonblocking(fd, 0)
                var tv = timeval(tv_sec: Int(timeout / 1000), tv_usec: 0)
                setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
                setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

                guard let sess = libssh2_session_init_ex(nil, nil, nil, nil) else {
                    Darwin.close(fd)
                    throw YuanFTPError.connectionFailed("无法初始化 libssh2 会话")
                }
                libssh2_session_set_blocking(sess, 1)
                libssh2_session_set_timeout(sess, Int(timeout))

                let hs = libssh2_session_handshake(sess, fd)
                if hs != 0 {
                    libssh2_session_free(sess)
                    Darwin.close(fd)
                    throw YuanFTPError.connectionFailed("SSH 握手失败（错误码 \(hs)）")
                }

                let bannerPtr = libssh2_session_banner_get(sess)
                let banner = bannerPtr.map { String(cString: $0) } ?? "SSH"

                var authenticated = false
                if !keyPath.isEmpty && FileManager.default.fileExists(atPath: (keyPath as NSString).expandingTildeInPath) {
                    let expanded = (keyPath as NSString).expandingTildeInPath
                    let rc = user.withCString { cUser in
                        expanded.withCString { cKey in
                            secret.withCString { cPass in
                                libssh2_userauth_publickey_fromfile_ex(
                                    sess,
                                    cUser,
                                    UInt32(strlen(cUser)),
                                    nil,
                                    cKey,
                                    secret.isEmpty ? nil : cPass
                                )
                            }
                        }
                    }
                    if rc == 0 {
                        authenticated = true
                    }
                }

                if !authenticated {
                    let rc = user.withCString { cUser in
                        secret.withCString { cPass in
                            libssh2_userauth_password_ex(
                                sess,
                                cUser,
                                UInt32(strlen(cUser)),
                                cPass,
                                UInt32(strlen(cPass)),
                                nil
                            )
                        }
                    }
                    if rc == 0 {
                        authenticated = true
                    }
                }

                if !authenticated {
                    // Fallback to keyboard-interactive (common on modern OpenSSH servers).
                    let rc = user.withCString { cUser in
                        secret.withCString { cPass in
                            yuan_libssh2_kbdint_auth(sess, cUser, cPass)
                        }
                    }
                    if rc == 0 {
                        authenticated = true
                    }
                }

                guard authenticated else {
                    libssh2_session_disconnect_ex(sess, 11, "auth failed", "")
                    libssh2_session_free(sess)
                    Darwin.close(fd)
                    throw YuanFTPError.authenticationFailed("SFTP 密码或私钥认证失败")
                }

                guard let sftpPtr = libssh2_sftp_init(sess) else {
                    libssh2_session_disconnect_ex(sess, 11, "sftp init failed", "")
                    libssh2_session_free(sess)
                    Darwin.close(fd)
                    throw YuanFTPError.protocolError(nil, "无法初始化 SFTP 子系统")
                }

                var realBuf = [CChar](repeating: 0, count: 4096)
                let len = libssh2_sftp_symlink_ex(sftpPtr, ".", 1, &realBuf, UInt32(realBuf.count), LIBSSH2_SFTP_REALPATH)
                let home = len > 0 ? String(cString: realBuf) : "/"
                return (fd, SendablePointer(raw: sess), SendablePointer(raw: sftpPtr), home, banner)
            }

        self.sockFD = result.fd
        self.session = result.sess.raw
        self.sftp = result.sftpPtr.raw
        self.diagnostics.serverBanner = result.banner
        self.isConnected = true
        self.hasEverConnected = true
        self.lastSecret = secret

        let initPath = profile.initialPath == "/" ? result.home : ListingParser.normalizeRemotePath(profile.initialPath)
        self.currentPath = initPath
        log(.info, "SFTP 连接成功（\(result.banner)）· 当前目录：\(initPath)")
        return initPath
    }

    public func disconnect() async {
        userDisconnected = true
        hasEverConnected = false
        lastSecret = ""
        await closeSessionInternal()
    }

    private func closeSessionInternal() async {
        let fd = sockFD
        let sess = session.map { SendablePointer(raw: $0) }
        let sftpPtr = sftp.map { SendablePointer(raw: $0) }
        sockFD = -1
        session = nil
        sftp = nil
        isConnected = false
        guard fd >= 0 || sess != nil || sftpPtr != nil else { return }
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            queue.async {
                if let sftpPtr { libssh2_sftp_shutdown(sftpPtr.raw) }
                if let sess {
                    libssh2_session_disconnect_ex(sess.raw, 11, "bye", "")
                    libssh2_session_free(sess.raw)
                }
                if fd >= 0 { Darwin.close(fd) }
                cont.resume()
            }
        }
    }

    private func withAutoReconnect<T>(
        log: @escaping LogCallback,
        operation: () async throws -> T
    ) async throws -> T {
        if !isConnected && !userDisconnected && hasEverConnected {
            log(.info, "检测到 SFTP 连接已断开，正在自动重连...")
            let savedPath = currentPath
            _ = try await connect(secret: lastSecret, log: log)
            currentPath = savedPath
        }
        do {
            return try await operation()
        } catch {
            guard !userDisconnected && hasEverConnected && Self.isTransportDroppedError(error) else {
                throw error
            }
            log(.info, "检测到 SFTP 通道中断（\(error.localizedDescription)），正在自动重连...")
            let savedPath = currentPath
            _ = try await connect(secret: lastSecret, log: log)
            currentPath = savedPath
            return try await operation()
        }
    }

    private static func isTransportDroppedError(_ error: Error) -> Bool {
        if error is CancellationError { return false }
        guard let yErr = error as? YuanFTPError else { return false }
        switch yErr {
        case .connectionFailed, .timeout:
            return true
        case .ioError(let msg):
            return msg.contains("SFTP")
        case .protocolError(let code, let msg):
            return msg.contains("无法打开 SFTP 目录") && (code == 0 || code == nil)
        case .authenticationFailed, .tlsError, .notSupported, .cancelled, .invalidInput:
            return false
        }
    }

    public func listDirectory(
        path: String,
        encodingOverride: RemoteEncodingOption,
        log: @escaping LogCallback
    ) async throws -> DirectoryListingResult {
        try await withAutoReconnect(log: log) {
            try await self.listDirectoryOnce(path: path, encodingOverride: encodingOverride, log: log)
        }
    }

    private func listDirectoryOnce(
        path: String,
        encodingOverride: RemoteEncodingOption,
        log: @escaping LogCallback
    ) async throws -> DirectoryListingResult {
        guard isConnected, let rawSFTP = sftp else {
            throw YuanFTPError.connectionFailed("SFTP 未连接")
        }
        let sftpBox = SendablePointer(raw: rawSFTP)
        let target = ListingParser.normalizeRemotePath(path)

        let items: [RemoteItem] = try await runOnQueue { flag in
            let sftpPtr = sftpBox.raw
            guard let dirHandle = target.withCString({ cPath in
                libssh2_sftp_open_ex(sftpPtr, cPath, UInt32(strlen(cPath)), 0, 0, LIBSSH2_SFTP_OPENDIR)
            }) else {
                let err = libssh2_sftp_last_error(sftpPtr)
                throw YuanFTPError.protocolError(Int(err), "无法打开 SFTP 目录 \(target)")
            }
            defer { libssh2_sftp_close_handle(dirHandle) }

            var results: [RemoteItem] = []
            var nameBuf = [CChar](repeating: 0, count: 4096)
            var longBuf = [CChar](repeating: 0, count: 4096)
            var attrs = LIBSSH2_SFTP_ATTRIBUTES()

            while true {
                if flag.isCancelled { throw CancellationError() }
                let rc = libssh2_sftp_readdir_ex(dirHandle, &nameBuf, nameBuf.count, &longBuf, longBuf.count, &attrs)
                if rc == 0 { break }
                if rc < 0 {
                    throw YuanFTPError.ioError("读取 SFTP 目录失败（\(rc)）")
                }
                let rawBytes = Data(bytes: nameBuf, count: Int(rc))
                let effectiveEnc: RemoteEncodingOption = (encodingOverride == .auto) ? .utf8 : encodingOverride
                let name = EncodingDetector.decode(rawBytes, using: effectiveEnc)
                if name.isEmpty || name == "." || name == ".." { continue }

                let mode = attrs.permissions
                let isLink = (mode & 0xF000) == 0xA000
                var isDir = (mode & 0xF000) == 0x4000
                var size = (attrs.flags & UInt(LIBSSH2_SFTP_ATTR_SIZE)) != 0 ? Int64(attrs.filesize) : 0
                let fullPath = ListingParser.joinRemotePath(target, child: name)
                if isLink {
                    var targetAttrs = LIBSSH2_SFTP_ATTRIBUTES()
                    let statRC = fullPath.withCString { cFull in
                        libssh2_sftp_stat_ex(sftpPtr, cFull, UInt32(strlen(cFull)), LIBSSH2_SFTP_STAT, &targetAttrs)
                    }
                    if statRC == 0 {
                        isDir = (targetAttrs.permissions & 0xF000) == 0x4000
                        if !isDir && (targetAttrs.flags & UInt(LIBSSH2_SFTP_ATTR_SIZE)) != 0 {
                            size = Int64(targetAttrs.filesize)
                        }
                    }
                }
                let mtime = (attrs.flags & UInt(LIBSSH2_SFTP_ATTR_ACMODTIME)) != 0 ? Date(timeIntervalSince1970: TimeInterval(attrs.mtime)) : nil
                let permStr = String(format: "%04o", mode & 0o7777)

                results.append(
                    RemoteItem(
                        name: name,
                        rawNameBytes: rawBytes,
                        path: fullPath,
                        isDirectory: isDir,
                        isSymlink: isLink,
                        size: size,
                        modifiedAt: mtime,
                        permissions: permStr
                    )
                )
            }

            results.sort { lhs, rhs in
                if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
            return results
        }

        currentPath = target
        log(.info, "SFTP 列出目录 \(target)：\(items.count) 项")
        return DirectoryListingResult(path: target, items: items, diagnostics: diagnostics)
    }

    public func downloadFile(
        item: RemoteItem,
        to localURL: URL,
        resumeOffset: Int64,
        progress: @escaping ProgressCallback,
        log: @escaping LogCallback
    ) async throws -> Int64 {
        try await withAutoReconnect(log: log) {
            try await self.downloadFileOnce(item: item, to: localURL, resumeOffset: resumeOffset, progress: progress, log: log)
        }
    }

    private func downloadFileOnce(
        item: RemoteItem,
        to localURL: URL,
        resumeOffset: Int64,
        progress: @escaping ProgressCallback,
        log: @escaping LogCallback
    ) async throws -> Int64 {
        guard isConnected, let rawSFTP = sftp else {
            throw YuanFTPError.connectionFailed("SFTP 未连接")
        }
        let sftpBox = SendablePointer(raw: rawSFTP)
        let remotePath = item.path
        let total = item.size

        let received: Int64 = try await runOnQueue { flag in
            let sftpPtr = sftpBox.raw
            guard let rHandle = remotePath.withCString({ cPath in
                libssh2_sftp_open_ex(sftpPtr, cPath, UInt32(strlen(cPath)), UInt(LIBSSH2_FXF_READ), 0, LIBSSH2_SFTP_OPENFILE)
            }) else {
                let err = libssh2_sftp_last_error(sftpPtr)
                throw YuanFTPError.protocolError(Int(err), "无法打开远端文件 \(item.name)")
            }
            defer { libssh2_sftp_close_handle(rHandle) }

            let dir = localURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

            var offset: Int64 = 0
            if resumeOffset > 0 && FileManager.default.fileExists(atPath: localURL.path) {
                libssh2_sftp_seek64(rHandle, UInt64(resumeOffset))
                offset = resumeOffset
            } else {
                FileManager.default.createFile(atPath: localURL.path, contents: nil)
            }

            guard let wHandle = try? FileHandle(forWritingTo: localURL) else {
                throw YuanFTPError.ioError("无法写入本地文件")
            }
            defer { try? wHandle.close() }
            if offset > 0 { try wHandle.seek(toOffset: UInt64(offset)) }

            var buffer = [CChar](repeating: 0, count: 131_072)
            progress(offset, total)
            while true {
                if flag.isCancelled { throw CancellationError() }
                let n = libssh2_sftp_read(rHandle, &buffer, buffer.count)
                if n == 0 { break }
                if n < 0 {
                    throw YuanFTPError.ioError("SFTP 读取中断（\(n)）")
                }
                let data = Data(bytes: buffer, count: n)
                try wHandle.write(contentsOf: data)
                offset += Int64(n)
                progress(offset, total)
            }
            return offset
        }

        if AppSettings.shared.preserveRemoteTimestamp, let mdate = item.modifiedAt {
            TimeCalibrator.applyModificationDate(mdate, toLocalURL: localURL)
        }
        log(.info, "SFTP 下载完成：\(item.name)（\(received) B）")
        return received
    }

    public func downloadRange(
        item: RemoteItem,
        startOffset: Int64,
        length: Int64,
        to localFileURL: URL,
        writeOffset: Int64,
        progress: @escaping @Sendable (Int64) -> Void,
        log: @escaping LogCallback
    ) async throws -> Int64 {
        guard isConnected, let rawSFTP = sftp else {
            throw YuanFTPError.connectionFailed("SFTP 未连接")
        }
        guard length > 0 else { return 0 }
        let sftpBox = SendablePointer(raw: rawSFTP)
        let remotePath = item.path

        return try await runOnQueue { flag in
            let sftpPtr = sftpBox.raw
            guard let rHandle = remotePath.withCString({ cPath in
                libssh2_sftp_open_ex(sftpPtr, cPath, UInt32(strlen(cPath)), UInt(LIBSSH2_FXF_READ), 0, LIBSSH2_SFTP_OPENFILE)
            }) else {
                let err = libssh2_sftp_last_error(sftpPtr)
                throw YuanFTPError.protocolError(Int(err), "无法打开远端文件 \(item.name)")
            }
            defer { libssh2_sftp_close_handle(rHandle) }

            libssh2_sftp_seek64(rHandle, UInt64(startOffset))

            guard let wHandle = try? FileHandle(forWritingTo: localFileURL) else {
                throw YuanFTPError.ioError("无法写入本地分段文件")
            }
            defer { try? wHandle.close() }
            try wHandle.seek(toOffset: UInt64(writeOffset))

            var buffer = [CChar](repeating: 0, count: 131_072)
            var received: Int64 = 0
            while received < length {
                if flag.isCancelled { throw CancellationError() }
                let want = Int(min(Int64(buffer.count), length - received))
                let n = libssh2_sftp_read(rHandle, &buffer, want)
                if n == 0 { break }
                if n < 0 {
                    throw YuanFTPError.ioError("SFTP 分段读取中断（\(n)）")
                }
                let data = Data(bytes: buffer, count: n)
                try wHandle.write(contentsOf: data)
                received += Int64(n)
                progress(received)
            }
            return received
        }
    }

    public func uploadFile(
        from localURL: URL,
        toRemotePath remotePath: String,
        resumeOffset: Int64,
        progress: @escaping ProgressCallback,
        log: @escaping LogCallback
    ) async throws -> UploadOutcome {
        try await withAutoReconnect(log: log) {
            try await self.uploadFileOnce(from: localURL, toRemotePath: remotePath, resumeOffset: resumeOffset, progress: progress, log: log)
        }
    }

    private func uploadFileOnce(
        from localURL: URL,
        toRemotePath remotePath: String,
        resumeOffset: Int64,
        progress: @escaping ProgressCallback,
        log: @escaping LogCallback
    ) async throws -> UploadOutcome {
        guard isConnected, let rawSFTP = sftp else {
            throw YuanFTPError.connectionFailed("SFTP 未连接")
        }
        let sftpBox = SendablePointer(raw: rawSFTP)

        let attrs = try FileManager.default.attributesOfItem(atPath: localURL.path)
        let total = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        // Keep UTF-8 NFC untouched.
        let normalizedRemote = remotePath.precomposedStringWithCanonicalMapping

        let sent: Int64 = try await runOnQueue { flag in
            let sftpPtr = sftpBox.raw
            let flags = UInt(LIBSSH2_FXF_WRITE | LIBSSH2_FXF_CREAT | (resumeOffset > 0 ? 0 : LIBSSH2_FXF_TRUNC))
            guard let wHandle = normalizedRemote.withCString({ cPath in
                libssh2_sftp_open_ex(sftpPtr, cPath, UInt32(strlen(cPath)), flags, 0o644, LIBSSH2_SFTP_OPENFILE)
            }) else {
                let err = libssh2_sftp_last_error(sftpPtr)
                throw YuanFTPError.protocolError(Int(err), "无法在远端创建文件 \(normalizedRemote)")
            }
            defer { libssh2_sftp_close_handle(wHandle) }

            if resumeOffset > 0 {
                libssh2_sftp_seek64(wHandle, UInt64(resumeOffset))
            }

            guard let rHandle = try? FileHandle(forReadingFrom: localURL) else {
                throw YuanFTPError.ioError("无法读取本地文件")
            }
            defer { try? rHandle.close() }
            if resumeOffset > 0 { try rHandle.seek(toOffset: UInt64(resumeOffset)) }

            var offset = resumeOffset
            progress(offset, total)
            while true {
                if flag.isCancelled { throw CancellationError() }
                let chunk = try rHandle.read(upToCount: 131_072) ?? Data()
                if chunk.isEmpty { break }
                try chunk.withUnsafeBytes { raw in
                    guard let base = raw.baseAddress?.assumingMemoryBound(to: CChar.self) else { return }
                    var writtenTotal = 0
                    while writtenTotal < chunk.count {
                        if flag.isCancelled { throw CancellationError() }
                        let w = libssh2_sftp_write(wHandle, base.advanced(by: writtenTotal), chunk.count - writtenTotal)
                        if w < 0 {
                            throw YuanFTPError.ioError("SFTP 写入失败（\(w)）")
                        }
                        writtenTotal += w
                    }
                }
                offset += Int64(chunk.count)
                progress(offset, total)
            }
            return offset
        }

        let ok = (sent == total)
        log(.info, "SFTP 上传完成：\(normalizedRemote)（\(sent) B）")
        return UploadOutcome(remotePath: normalizedRemote, bytesSent: sent, verifiedByServer: ok, verificationNote: ok ? "已完整写入 \(sent) B" : "写入字节不一致")
    }

    public func createDirectory(path: String, log: @escaping LogCallback) async throws {
        try await withAutoReconnect(log: log) {
            try await self.createDirectoryOnce(path: path, log: log)
        }
    }

    private func createDirectoryOnce(path: String, log: @escaping LogCallback) async throws {
        guard isConnected, let rawSFTP = sftp else {
            throw YuanFTPError.connectionFailed("SFTP 未连接")
        }
        let sftpBox = SendablePointer(raw: rawSFTP)
        let target = ListingParser.normalizeRemotePath(path).precomposedStringWithCanonicalMapping
        try await runOnQueue { _ in
            let sftpPtr = sftpBox.raw
            let rc = target.withCString { cPath in
                libssh2_sftp_mkdir_ex(sftpPtr, cPath, UInt32(strlen(cPath)), 0o755)
            }
            if rc != 0 {
                throw YuanFTPError.protocolError(Int(rc), "创建 SFTP 目录失败：\(target)")
            }
        }
        log(.info, "已创建目录：\(target)")
    }

    public func deleteItem(item: RemoteItem, log: @escaping LogCallback) async throws {
        try await withAutoReconnect(log: log) {
            try await self.deleteItemOnce(item: item, log: log)
        }
    }

    private func deleteItemOnce(item: RemoteItem, log: @escaping LogCallback) async throws {
        guard isConnected, let rawSFTP = sftp else {
            throw YuanFTPError.connectionFailed("SFTP 未连接")
        }
        let sftpBox = SendablePointer(raw: rawSFTP)
        let target = item.path
        let isDir = item.isDirectory
        try await runOnQueue { _ in
            let sftpPtr = sftpBox.raw
            let rc = target.withCString { cPath in
                if isDir {
                    return libssh2_sftp_rmdir_ex(sftpPtr, cPath, UInt32(strlen(cPath)))
                } else {
                    return libssh2_sftp_unlink_ex(sftpPtr, cPath, UInt32(strlen(cPath)))
                }
            }
            if rc != 0 {
                throw YuanFTPError.protocolError(Int(rc), "删除失败：\(item.name)")
            }
        }
        log(.info, "已删除：\(target)")
    }

    public func renameItem(item: RemoteItem, toNewPath newPath: String, log: @escaping LogCallback) async throws {
        try await withAutoReconnect(log: log) {
            try await self.renameItemOnce(item: item, toNewPath: newPath, log: log)
        }
    }

    private func renameItemOnce(item: RemoteItem, toNewPath newPath: String, log: @escaping LogCallback) async throws {
        guard isConnected, let rawSFTP = sftp else {
            throw YuanFTPError.connectionFailed("SFTP 未连接")
        }
        let sftpBox = SendablePointer(raw: rawSFTP)
        let oldP = item.path
        let newP = newPath.precomposedStringWithCanonicalMapping
        try await runOnQueue { _ in
            let sftpPtr = sftpBox.raw
            let rc = oldP.withCString { cOld in
                newP.withCString { cNew in
                    libssh2_sftp_rename_ex(sftpPtr, cOld, UInt32(strlen(cOld)), cNew, UInt32(strlen(cNew)), Int(LIBSSH2_SFTP_RENAME_OVERWRITE))
                }
            }
            if rc != 0 {
                throw YuanFTPError.protocolError(Int(rc), "重命名失败")
            }
        }
        log(.info, "已重命名：\(oldP) -> \(newP)")
    }

    public func sendRawCommand(_ command: String, log: @escaping LogCallback) async throws -> String {
        throw YuanFTPError.notSupported("SFTP 协议不支持原始 FTP 控制命令")
    }

    private func runOnQueue<T: Sendable>(_ work: @escaping @Sendable (CancelFlag) throws -> T) async throws -> T {
        try await runCancellableBlocking(on: queue, work)
    }
}
