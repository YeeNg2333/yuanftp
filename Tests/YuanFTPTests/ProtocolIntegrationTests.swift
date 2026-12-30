import Foundation
import Testing
import Darwin
@testable import YuanFTPCore

struct ProtocolIntegrationTests {
    @Test func loopbackFTPWithGBKListingAndUTF8Upload() async throws {
        let gbkEnc = RemoteEncodingOption.gb18030.stringEncoding
        let server = try MockFTPServer(encoding: gbkEnc)
        defer { server.stop() }

        let profile = ConnectionProfile(
            name: "MockFileServerFTP",
            protocolType: .ftp,
            host: "127.0.0.1",
            port: Int(server.port),
            username: "ops",
            isAnonymous: false,
            initialPath: "/",
            preferredEncoding: .auto,
            ftpTransferMode: .passiveOnly
        )
        let client = FTPClientEngine(profile: profile, timeoutSeconds: 5, uploadEncodingOverride: .utf8Only)
        _ = try await client.connect(secret: "pass123") { _, _ in }

        let listing = try await client.listDirectory(path: "/", encodingOverride: .auto) { _, _ in }
        #expect(listing.diagnostics.activeEncoding == .gb18030)
        #expect(listing.diagnostics.detectedFormat == .windowsDOS)
        let archiveFile = try #require(listing.items.first { $0.name == "第4版_文档.pptx" })

        // Verify CWD into an existing GBK Chinese directory succeeds losslessly
        let chineseDirListing = try await client.listDirectory(path: "/业务共享", encodingOverride: .auto) { _, _ in }
        #expect(chineseDirListing.path == "/业务共享")
        #expect(server.lastCWDRawBytes == "/业务共享".data(using: gbkEnc))

        let dlURL = FileManager.default.temporaryDirectory.appendingPathComponent("yuanftp_dl_\(UUID().uuidString).pptx")
        defer { try? FileManager.default.removeItem(at: dlURL) }
        let received = try await client.downloadFile(item: archiveFile, to: dlURL, resumeOffset: 0, progress: { _, _ in }) { _, _ in }
        #expect(received == Int64(server.samplePayload.count))
        #expect(try Data(contentsOf: dlURL) == server.samplePayload)

        let uploadContent = Data("Server Upload Content 2026".utf8)
        let ulURL = FileManager.default.temporaryDirectory.appendingPathComponent("yuanftp_ul_\(UUID().uuidString).docx")
        try uploadContent.write(to: ulURL)
        defer { try? FileManager.default.removeItem(at: ulURL) }

        let remoteUploadName = "部门_姓名_运维报告.docx"
        let outcome = try await client.uploadFile(from: ulURL, toRemotePath: "/\(remoteUploadName)", resumeOffset: 0, progress: { _, _ in }) { _, _ in }
        #expect(outcome.verifiedByServer)
        #expect(server.uploadedFileNameRawBytes == remoteUploadName.precomposedStringWithCanonicalMapping.data(using: .utf8))
        #expect(server.uploadedPayload == uploadContent)

        await client.disconnect()
    }

    @Test func loopbackFTPWithMatchServerGBKUpload() async throws {
        let gbkEnc = RemoteEncodingOption.gb18030.stringEncoding
        let server = try MockFTPServer(encoding: gbkEnc)
        defer { server.stop() }

        let profile = ConnectionProfile(
            name: "MockGBKServer",
            protocolType: .ftp,
            host: "127.0.0.1",
            port: Int(server.port),
            username: "ops",
            isAnonymous: false,
            initialPath: "/",
            preferredEncoding: .auto,
            ftpTransferMode: .passiveOnly
        )
        let client = FTPClientEngine(profile: profile, timeoutSeconds: 5, uploadEncodingOverride: .matchServer)
        _ = try await client.connect(secret: "pass123") { _, _ in }

        let listing = try await client.listDirectory(path: "/", encodingOverride: .auto) { _, _ in }
        #expect(listing.diagnostics.activeEncoding == .gb18030)

        let uploadContent = Data("GBK Filename Upload".utf8)
        let ulURL = FileManager.default.temporaryDirectory.appendingPathComponent("yuanftp_gbkul_\(UUID().uuidString).doc")
        try uploadContent.write(to: ulURL)
        defer { try? FileManager.default.removeItem(at: ulURL) }

        let remoteUploadName = "项目技术文档模板.doc"
        let outcome = try await client.uploadFile(from: ulURL, toRemotePath: "/\(remoteUploadName)", resumeOffset: 0, progress: { _, _ in }) { _, _ in }
        #expect(outcome.verifiedByServer)
        #expect(server.uploadedFileNameRawBytes == remoteUploadName.precomposedStringWithCanonicalMapping.data(using: gbkEnc))
        #expect(server.uploadedPayload == uploadContent)

        await client.disconnect()
    }

    @Test func loopbackFTPAutoReconnectsOn421IdleTimeout() async throws {
        let gbkEnc = RemoteEncodingOption.gb18030.stringEncoding
        let server = try MockFTPServer(encoding: gbkEnc, dropWith421OnCWDIndex: 2)
        defer { server.stop() }

        let profile = ConnectionProfile(
            name: "Mock421Server",
            protocolType: .ftp,
            host: "127.0.0.1",
            port: Int(server.port),
            username: "ops",
            isAnonymous: false,
            initialPath: "/",
            preferredEncoding: .auto,
            ftpTransferMode: .passiveOnly
        )
        let client = FTPClientEngine(profile: profile, timeoutSeconds: 5)
        _ = try await client.connect(secret: "pass123") { _, _ in }

        let rootListing = try await client.listDirectory(path: "/", encodingOverride: .auto) { _, _ in }
        #expect(rootListing.diagnostics.activeEncoding == .gb18030)
        #expect(server.connectionCount == 1)

        // Second CWD triggers 421 Connection timed out and closes the socket; engine must reconnect transparently.
        let subListing = try await client.listDirectory(path: "/业务共享", encodingOverride: .auto) { _, _ in }
        #expect(server.connectionCount == 2)
        #expect(subListing.path == "/业务共享")
        #expect(subListing.diagnostics.activeEncoding == .gb18030)
        let file = try #require(subListing.items.first { $0.name == "第4版_文档.pptx" })

        let dlURL = FileManager.default.temporaryDirectory.appendingPathComponent("yuanftp_421_dl_\(UUID().uuidString).pptx")
        defer { try? FileManager.default.removeItem(at: dlURL) }
        let received = try await client.downloadFile(item: file, to: dlURL, resumeOffset: 0, progress: { _, _ in }) { _, _ in }
        #expect(received == Int64(server.samplePayload.count))
        #expect(try Data(contentsOf: dlURL) == server.samplePayload)

        await client.disconnect()
    }

    @Test func loopbackTFTPGetAndPut() async throws {
        let server = try MockTFTPServer()
        defer { server.stop() }

        let profile = ConnectionProfile(
            name: "MockTFTP",
            protocolType: .tftp,
            host: "127.0.0.1",
            port: Int(server.port),
            tftpBlockSize: 1024,
            tftpMode: .octet
        )
        let client = TFTPClientEngine(profile: profile, timeoutSeconds: 2)
        _ = try await client.connect(secret: "") { _, _ in }

        let dlURL = FileManager.default.temporaryDirectory.appendingPathComponent("yuanftp_tftp_dl_\(UUID().uuidString).cfg")
        defer { try? FileManager.default.removeItem(at: dlURL) }
        let got = try await client.getFile(remoteFilename: "vrpcfg.cfg", to: dlURL, progress: { _, _ in }) { _, _ in }
        #expect(got == Int64(server.fixtureData.count))
        #expect(try Data(contentsOf: dlURL) == server.fixtureData)

        let ulPayload = Data(repeating: 0x5A, count: 2500)
        let ulURL = FileManager.default.temporaryDirectory.appendingPathComponent("yuanftp_tftp_ul_\(UUID().uuidString).bin")
        try ulPayload.write(to: ulURL)
        defer { try? FileManager.default.removeItem(at: ulURL) }
        let putBytes = try await client.putFile(from: ulURL, remoteFilename: "upload.bin", progress: { _, _ in }) { _, _ in }
        #expect(putBytes == Int64(ulPayload.count))
        #expect(server.receivedUpload == ulPayload)
    }

    @Test func loopbackS3SigV4Operations() async throws {
        let server = try MockS3Server()
        defer { server.stop() }

        let profile = ConnectionProfile(
            name: "MockS3",
            protocolType: .s3,
            s3Endpoint: "http://127.0.0.1:\(server.port)",
            s3Region: "us-east-1",
            s3Bucket: "archive",
            s3UsePathStyle: true,
            s3AccessKeyID: "AKIAEXAMPLE"
        )
        let client = S3ClientEngine(profile: profile, timeoutSeconds: 5)
        _ = try await client.connect(secret: "SECRETEXAMPLE") { _, _ in }

        let listing = try await client.listDirectory(path: "/", encodingOverride: .utf8) { _, _ in }
        #expect(listing.diagnostics.detectedFormat == .s3)
        #expect(listing.items.count == 2)
        #expect(server.sawSigV4Header)

        let fileItem = try #require(listing.items.first { !$0.isDirectory })
        let dlURL = FileManager.default.temporaryDirectory.appendingPathComponent("yuanftp_s3_dl_\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: dlURL) }
        _ = try await client.downloadFile(item: fileItem, to: dlURL, resumeOffset: 0, progress: { _, _ in }) { _, _ in }
        #expect(try Data(contentsOf: dlURL) == Data("Hello S3!".utf8))

        let ulURL = FileManager.default.temporaryDirectory.appendingPathComponent("yuanftp_s3_ul_\(UUID().uuidString).txt")
        try Data("Uploaded S3 Data".utf8).write(to: ulURL)
        defer { try? FileManager.default.removeItem(at: ulURL) }
        let res = try await client.uploadFile(from: ulURL, toRemotePath: "/hw.txt", resumeOffset: 0, progress: { _, _ in }) { _, _ in }
        #expect(res.verifiedByServer)
        #expect(server.putBody == Data("Uploaded S3 Data".utf8))
    }

    @Test func loopbackS3MultiEndpointParallelDownload() async throws {
        let server = try MockS3Server()
        defer { server.stop() }

        let profile = ConnectionProfile(
            name: "MockS3Multi",
            protocolType: .s3,
            s3Endpoint: "http://127.0.0.1:\(server.port)",
            s3Region: "us-east-1",
            s3Bucket: "archive",
            s3UsePathStyle: true,
            s3AccessKeyID: "AKIAEXAMPLE"
        )
        let item = RemoteItem(
            name: "large.bin",
            path: "/large.bin",
            isDirectory: false,
            size: Int64(server.largePayload.count)
        )
        let dlURL = FileManager.default.temporaryDirectory.appendingPathComponent("yuanftp_multi_\(UUID().uuidString).bin")
        defer { try? FileManager.default.removeItem(at: dlURL) }

        let result = try await MultiEndpointDownloader.download(
            profile: profile,
            secret: "SECRETEXAMPLE",
            timeoutSeconds: 5,
            item: item,
            to: dlURL,
            endpointCount: 4,
            minBytesPerSegment: 16 * 1024,
            progress: { _, _ in },
            log: { _, _ in }
        )
        #expect(result.usedEndpoints == 4)
        #expect(result.bytesReceived == Int64(server.largePayload.count))
        #expect(server.rangeRequestCount >= 4)
        #expect(try Data(contentsOf: dlURL) == server.largePayload)
    }

    @Test func loopbackS3StreamingDownloadEmitsProgressAndSupportsResume() async throws {
        let server = try MockS3Server()
        defer { server.stop() }

        let profile = ConnectionProfile(
            name: "MockS3Stream",
            protocolType: .s3,
            s3Endpoint: "http://127.0.0.1:\(server.port)",
            s3Region: "us-east-1",
            s3Bucket: "archive",
            s3UsePathStyle: true,
            s3AccessKeyID: "AKIAEXAMPLE"
        )
        let client = S3ClientEngine(profile: profile, timeoutSeconds: 5)
        _ = try await client.connect(secret: "SECRETEXAMPLE") { _, _ in }
        defer { Task { await client.disconnect() } }

        let item = RemoteItem(
            name: "large.bin",
            path: "/large.bin",
            isDirectory: false,
            size: Int64(server.largePayload.count)
        )
        let dlURL = FileManager.default.temporaryDirectory.appendingPathComponent("yuanftp_s3_stream_\(UUID().uuidString).bin")
        defer { try? FileManager.default.removeItem(at: dlURL) }

        let lock = NSLock()
        let box = ProgressBox()
        let got = try await client.downloadFile(item: item, to: dlURL, resumeOffset: 0, progress: { done, total in
            lock.lock(); box.events.append((done, total)); lock.unlock()
        }) { _, _ in }
        #expect(got == Int64(server.largePayload.count))
        #expect(try Data(contentsOf: dlURL) == server.largePayload)
        #expect(box.events.count >= 2)
        #expect(box.events.last?.0 == Int64(server.largePayload.count))

        // Truncate to first 4096 bytes and resume.
        let prefix = server.largePayload.prefix(4096)
        try Data(prefix).write(to: dlURL)
        let resumed = try await client.downloadFile(item: item, to: dlURL, resumeOffset: 4096, progress: { _, _ in }) { _, _ in }
        #expect(resumed == Int64(server.largePayload.count))
        #expect(server.rangeRequestCount >= 1)
        #expect(try Data(contentsOf: dlURL) == server.largePayload)
    }

    @Test func ftpListDirectoryForIndexSkipsRedundantPWDAndListsCleanly() async throws {
        let gbkEnc = RemoteEncodingOption.gb18030.stringEncoding
        let server = try MockFTPServer(encoding: gbkEnc)
        defer { server.stop() }

        let profile = ConnectionProfile(
            name: "MockIndexPWD",
            protocolType: .ftp,
            host: "127.0.0.1",
            port: Int(server.port),
            username: "ops",
            isAnonymous: false,
            initialPath: "/",
            preferredEncoding: .auto,
            ftpTransferMode: .passiveOnly
        )
        let client = FTPClientEngine(profile: profile, timeoutSeconds: 5)
        _ = try await client.connect(secret: "pass123") { _, _ in }

        let pwdAfterConnect = server.pwdCount
        let indexListing = try await client.listDirectoryForIndex(path: "/业务共享", encodingOverride: .auto) { _, _ in }
        #expect(indexListing.path == "/业务共享")
        #expect(indexListing.items.first?.name == "第4版_文档.pptx")
        #expect(server.pwdCount == pwdAfterConnect)

        let normalListing = try await client.listDirectory(path: "/", encodingOverride: .auto) { _, _ in }
        #expect(normalListing.path == "/")
        #expect(server.pwdCount == pwdAfterConnect + 1)

        await client.disconnect()
    }

    @Test func ftpFastWorkerSeedConnectsAndListsCleanly() async throws {
        let gbkEnc = RemoteEncodingOption.gb18030.stringEncoding
        let server = try MockFTPServer(encoding: gbkEnc)
        defer { server.stop() }

        let profile = ConnectionProfile(
            name: "MockSeedWorker",
            protocolType: .ftp,
            host: "127.0.0.1",
            port: Int(server.port),
            username: "ops",
            isAnonymous: false,
            initialPath: "/",
            preferredEncoding: .auto,
            ftpTransferMode: .passiveOnly
        )
        let mainClient = FTPClientEngine(profile: profile, timeoutSeconds: 5)
        _ = try await mainClient.connect(secret: "pass123") { _, _ in }
        let seed = try #require(await mainClient.exportWorkerSeed())
        await mainClient.disconnect()

        let worker = FTPClientEngine(profile: profile, timeoutSeconds: 5)
        _ = try await worker.connectAsWorker(secret: "pass123", seed: seed) { _, _ in }
        let listing = try await worker.listDirectoryForIndex(path: "/业务共享", encodingOverride: .auto) { _, _ in }
        #expect(listing.items.first?.name == "第4版_文档.pptx")
        await worker.disconnect()
    }

    @Test func ftpDirectMLSDPathSkipsCWDAndFallsBackCleanly() async throws {
        let server = try MockFTPServer(encoding: .utf8, advertiseMLSD: true)
        defer { server.stop() }

        let profile = ConnectionProfile(
            name: "MockDirectMLSD",
            protocolType: .ftp,
            host: "127.0.0.1",
            port: Int(server.port),
            username: "ops",
            isAnonymous: false,
            initialPath: "/",
            preferredEncoding: .utf8,
            ftpTransferMode: .passiveOnly
        )
        let client = FTPClientEngine(profile: profile, timeoutSeconds: 5)
        _ = try await client.connect(secret: "pass123") { _, _ in }
        let cwdAfterConnect = server.cwdCount
        let res = try await client.listDirectoryForIndex(path: "/direct_dir", encodingOverride: .utf8) { _, _ in }
        #expect(res.items.first?.name == "direct_file.txt")
        #expect(server.cwdCount == cwdAfterConnect)
        #expect(server.mlsdCount >= 1)
        await client.disconnect()
    }

    @Test func ftpSpaceInPathSkipsDirectMLSDAndUsesCWD() async throws {
        let server = try MockFTPServer(encoding: .utf8, advertiseMLSD: true)
        defer { server.stop() }

        let profile = ConnectionProfile(
            name: "MockSpaceMLSD",
            protocolType: .ftp,
            host: "127.0.0.1",
            port: Int(server.port),
            username: "ops",
            isAnonymous: false,
            initialPath: "/",
            preferredEncoding: .utf8,
            ftpTransferMode: .passiveOnly
        )
        let client = FTPClientEngine(profile: profile, timeoutSeconds: 5)
        _ = try await client.connect(secret: "pass123") { _, _ in }

        let spacePath = "/网络空间安全学院/(2026-2027-1)-NN3022-01 网络安全攻防与逆向"
        let cwdBefore = server.cwdCount
        let res = try await client.listDirectoryForIndex(path: spacePath, encodingOverride: .utf8) { _, _ in }
        #expect(res.items.first?.name == "direct_file.txt")
        // Must have fallen back to CWD + bare MLSD without attempting direct `MLSD <spacePath>`.
        #expect(server.cwdCount == cwdBefore + 1)
        #expect(server.lastMLSDArgBytes?.isEmpty == true)

        let normalRes = try await client.listDirectory(path: spacePath, encodingOverride: .utf8) { _, _ in }
        #expect(normalRes.path == spacePath)
        await client.disconnect()
    }

    @Test func socketTLSStreamCancelsPromptly() throws {
        let (listenFD, port) = try makeBoundTCPListener()
        var acceptedFD: Int32 = -1
        let acceptDone = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            acceptedFD = accept(listenFD, nil, nil)
            acceptDone.signal()
        }
        defer {
            if acceptedFD >= 0 { Darwin.close(acceptedFD) }
            Darwin.close(listenFD)
        }

        let stream = SocketTLSStream()
        try stream.connect(host: "127.0.0.1", port: Int(port), timeoutMs: 3000)
        defer { stream.close() }
        _ = acceptDone.wait(timeout: .now() + 2.0)

        let flag = CancelFlag()
        stream.cancelFlag = flag
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.12) {
            flag.cancel()
        }

        let start = CFAbsoluteTimeGetCurrent()
        var didCancel = false
        do {
            _ = try stream.readAll(timeoutMs: 30_000)
        } catch is CancellationError {
            didCancel = true
        }
        let elapsed = CFAbsoluteTimeGetCurrent() - start
        #expect(didCancel)
        #expect(elapsed < 1.0)
    }

    @Test func ftpAutoRecoversFrom451PendingCommandWithoutDroppingListing() async throws {
        let server = try MockFTPServer(encoding: .utf8, dropWith451OnCWDIndex: 1, advertiseMLSD: true)
        defer { server.stop() }

        let profile = ConnectionProfile(
            name: "Mock451",
            protocolType: .ftp,
            host: "127.0.0.1",
            port: Int(server.port),
            username: "ops",
            isAnonymous: false,
            initialPath: "/",
            preferredEncoding: .utf8,
            ftpTransferMode: .passiveOnly
        )
        let client = FTPClientEngine(profile: profile, timeoutSeconds: 5)
        _ = try await client.connect(secret: "pass123") { _, _ in }

        let res = try await client.listDirectoryForIndex(path: "/网络空间安全学院/(2026-2027-1)-NN3022-01 网络安全攻防与逆向", encodingOverride: .utf8) { _, _ in }
        #expect(res.items.first?.name == "direct_file.txt")
        #expect(server.connectionCount >= 2)
        await client.disconnect()
    }

    @Test func ftpIndexWorkerProberClampsManualCountToServerMaxAndFlagsLimit() async throws {
        // 1 mainClient + max 2 concurrent worker slots = 3 total.
        let server = try MockFTPServer(encoding: .utf8, advertiseMLSD: true, maxConcurrentClients: 3)
        defer { server.stop() }

        let profile = ConnectionProfile(
            name: "MockCap3",
            protocolType: .ftp,
            host: "127.0.0.1",
            port: Int(server.port),
            username: "ops",
            isAnonymous: false,
            initialPath: "/",
            preferredEncoding: .utf8,
            ftpTransferMode: .passiveOnly
        )
        let mainClient = FTPClientEngine(profile: profile, timeoutSeconds: 5)
        _ = try await mainClient.connect(secret: "pass123") { _, _ in }
        let seed = await mainClient.exportWorkerSeed()

        let probe = await RemoteIndexWorkerPoolProber.acquireWorkers(
            mode: .manual,
            manualCount: 6,
            workerProfile: profile,
            secret: "pass123",
            seed: seed,
            baseTimeoutSeconds: 5
        )
        #expect(probe.mode == .manual)
        #expect(probe.requestedWorkers == 6)
        #expect(probe.workers.count == 2)
        #expect(probe.effectiveWorkers == 2)
        #expect(probe.serverLimited == true)
        #expect(probe.usesSharedSingleChannel == false)

        // All 3 connections (2 workers + mainClient) must list cleanly without contention.
        async let r0 = probe.workers[0].listDirectoryForIndex(path: "/", encodingOverride: .utf8) { _, _ in }
        async let r1 = probe.workers[1].listDirectoryForIndex(path: "/", encodingOverride: .utf8) { _, _ in }
        async let rm = mainClient.listDirectory(path: "/", encodingOverride: .utf8) { _, _ in }
        let (l0, l1, lm) = try await (r0, r1, rm)
        #expect(l0.items.first?.name == "direct_file.txt")
        #expect(l1.items.first?.name == "direct_file.txt")
        #expect(lm.items.first?.name == "direct_file.txt")

        for w in probe.workers { await w.disconnect() }
        await mainClient.disconnect()
    }

    @Test func ftpIndexWorkerProberFallsBackToSharedSingleChannelOnStrict1SlotServer() async throws {
        // Strict 1-connection server: only mainClient fits; zero extra workers allowed.
        let server = try MockFTPServer(encoding: .utf8, advertiseMLSD: true, maxConcurrentClients: 1)
        defer { server.stop() }

        let profile = ConnectionProfile(
            name: "MockCap1",
            protocolType: .ftp,
            host: "127.0.0.1",
            port: Int(server.port),
            username: "ops",
            isAnonymous: false,
            initialPath: "/",
            preferredEncoding: .utf8,
            ftpTransferMode: .passiveOnly
        )
        let mainClient = FTPClientEngine(profile: profile, timeoutSeconds: 5)
        _ = try await mainClient.connect(secret: "pass123") { _, _ in }
        let seed = await mainClient.exportWorkerSeed()

        let manualProbe = await RemoteIndexWorkerPoolProber.acquireWorkers(
            mode: .manual,
            manualCount: 4,
            workerProfile: profile,
            secret: "pass123",
            seed: seed,
            baseTimeoutSeconds: 5
        )
        #expect(manualProbe.workers.isEmpty)
        #expect(manualProbe.effectiveWorkers == 1)
        #expect(manualProbe.serverLimited == true)
        #expect(manualProbe.usesSharedSingleChannel == true)

        let autoProbe = await RemoteIndexWorkerPoolProber.acquireWorkers(
            mode: .autoMaximize,
            manualCount: 4,
            workerProfile: profile,
            secret: "pass123",
            seed: seed,
            baseTimeoutSeconds: 5
        )
        #expect(autoProbe.workers.isEmpty)
        #expect(autoProbe.requestedWorkers == AppSettings.autoMaximizeWorkerCeiling)
        #expect(autoProbe.effectiveWorkers == 1)
        #expect(autoProbe.serverLimited == true)
        #expect(autoProbe.usesSharedSingleChannel == true)

        let mainList = try await mainClient.listDirectory(path: "/", encodingOverride: .utf8) { _, _ in }
        #expect(mainList.items.first?.name == "direct_file.txt")
        await mainClient.disconnect()
    }

    @Test func ftpIndexWorkerProberAutoMaximizeScalesUpToCeilingOnUncappedServer() async throws {
        let server = try MockFTPServer(encoding: .utf8, advertiseMLSD: true, maxConcurrentClients: nil)
        defer { server.stop() }

        let profile = ConnectionProfile(
            name: "MockUncapped",
            protocolType: .ftp,
            host: "127.0.0.1",
            port: Int(server.port),
            username: "ops",
            isAnonymous: false,
            initialPath: "/",
            preferredEncoding: .utf8,
            ftpTransferMode: .passiveOnly
        )
        let mainClient = FTPClientEngine(profile: profile, timeoutSeconds: 5)
        _ = try await mainClient.connect(secret: "pass123") { _, _ in }
        let seed = await mainClient.exportWorkerSeed()

        let probe = await RemoteIndexWorkerPoolProber.acquireWorkers(
            mode: .autoMaximize,
            manualCount: 2,
            workerProfile: profile,
            secret: "pass123",
            seed: seed,
            baseTimeoutSeconds: 5
        )
        #expect(probe.mode == .autoMaximize)
        #expect(probe.requestedWorkers == AppSettings.autoMaximizeWorkerCeiling)
        #expect(probe.workers.count == AppSettings.autoMaximizeWorkerCeiling)
        #expect(probe.effectiveWorkers == AppSettings.autoMaximizeWorkerCeiling)
        #expect(probe.serverLimited == false)
        #expect(probe.usesSharedSingleChannel == false)

        for w in probe.workers { await w.disconnect() }
        await mainClient.disconnect()
    }
}

// MARK: - Minimal Loopback Test Servers

private func makeBoundTCPListener() throws -> (Int32, UInt16) {
    let fd = socket(AF_INET, SOCK_STREAM, 0)
    guard fd >= 0 else { throw POSIXError(.EIO) }
    var yes: Int32 = 1
    setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
    var sin = sockaddr_in()
    sin.sin_family = sa_family_t(AF_INET)
    sin.sin_addr.s_addr = inet_addr("127.0.0.1")
    sin.sin_port = 0
    let b = withUnsafePointer(to: &sin) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
        }
    }
    guard b == 0, listen(fd, 16) == 0 else {
        Darwin.close(fd)
        throw POSIXError(.EADDRINUSE)
    }
    var len = socklen_t(MemoryLayout<sockaddr_in>.size)
    withUnsafeMutablePointer(to: &sin) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            _ = getsockname(fd, $0, &len)
        }
    }
    return (fd, UInt16(bigEndian: sin.sin_port))
}

private final class MockFTPServer: @unchecked Sendable {
    let listenFD: Int32
    let port: UInt16
    let encoding: String.Encoding
    let dropWith421OnCWDIndex: Int?
    let dropWith451OnCWDIndex: Int?
    let advertiseMLSD: Bool
    let maxConcurrentClients: Int?
    let samplePayload = Data("PPTX-MOCK-DATA-1234567890".utf8)
    private let stateLock = NSLock()
    var lastCWDRawBytes: Data?
    var uploadedFileNameRawBytes: Data?
    var uploadedPayload: Data?
    var connectionCount = 0
    var activeConnections = 0
    var cwdCount = 0
    var pwdCount = 0
    var mlsdCount = 0
    var lastMLSDArgBytes: Data?
    private var running = true

    init(
        encoding: String.Encoding,
        dropWith421OnCWDIndex: Int? = nil,
        dropWith451OnCWDIndex: Int? = nil,
        advertiseMLSD: Bool = false,
        maxConcurrentClients: Int? = nil
    ) throws {
        self.encoding = encoding
        self.dropWith421OnCWDIndex = dropWith421OnCWDIndex
        self.dropWith451OnCWDIndex = dropWith451OnCWDIndex
        self.advertiseMLSD = advertiseMLSD
        self.maxConcurrentClients = maxConcurrentClients
        let (fd, p) = try makeBoundTCPListener()
        self.listenFD = fd
        self.port = p
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            self?.serve()
        }
    }

    func stop() {
        running = false
        Darwin.close(listenFD)
    }

    private func serve() {
        while running {
            let clientFD = accept(listenFD, nil, nil)
            guard clientFD >= 0 else { break }
            stateLock.lock()
            connectionCount += 1
            activeConnections += 1
            let overLimit = maxConcurrentClients.map { activeConnections > $0 } ?? false
            stateLock.unlock()

            if overLimit {
                let d = Data("421 Too many connections from this IP\r\n".utf8)
                d.withUnsafeBytes { _ = Darwin.send(clientFD, $0.baseAddress, d.count, 0) }
                Darwin.close(clientFD)
                stateLock.lock()
                activeConnections -= 1
                stateLock.unlock()
                continue
            }

            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                defer {
                    Darwin.close(clientFD)
                    self?.stateLock.lock()
                    self?.activeConnections -= 1
                    self?.stateLock.unlock()
                }
                self?.serveClient(clientFD)
            }
        }
    }

    private func serveClient(_ clientFD: Int32) {
        func sendLine(_ str: String) {
            let d = Data((str + "\r\n").utf8)
            d.withUnsafeBytes { _ = Darwin.send(clientFD, $0.baseAddress, d.count, 0) }
        }
        sendLine("220 MockFileServer Windows IIS FTP Ready")

        var currentDirBytes = Data("/".utf8)
        var dataListenerFD: Int32 = -1
        var lineBuf = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)
        var keepOpen = true
        defer {
            if dataListenerFD >= 0 { Darwin.close(dataListenerFD) }
        }

        while running && keepOpen {
            if let lf = lineBuf.firstIndex(of: 0x0A) {
                var rawLine = Data(lineBuf[lineBuf.startIndex..<lf])
                lineBuf.removeSubrange(lineBuf.startIndex...lf)
                if rawLine.last == 0x0D { rawLine.removeLast() }
                guard let sp = rawLine.firstIndex(of: 0x20) else {
                    let verb = (String(data: rawLine, encoding: .ascii) ?? "").uppercased()
                    handle(verb: verb, argBytes: Data())
                    continue
                }
                let verb = (String(data: rawLine[rawLine.startIndex..<sp], encoding: .ascii) ?? "").uppercased()
                let argBytes = Data(rawLine[rawLine.index(after: sp)..<rawLine.endIndex])
                handle(verb: verb, argBytes: argBytes)
                continue
            }
            let n = recv(clientFD, &chunk, chunk.count, 0)
            if n <= 0 { break }
            lineBuf.append(contentsOf: chunk[0..<n])
        }

        func handle(verb: String, argBytes: Data) {
            switch verb {
            case "USER": sendLine("331 Password required")
            case "PASS": sendLine("230 Logged in")
            case "FEAT":
                sendLine("211-Extensions supported:")
                sendLine(" UTF8")
                sendLine(" SIZE")
                if advertiseMLSD {
                    sendLine(" MLST Type*;Size*;Modify*;Perm;")
                }
                sendLine("211 End")
            case "OPTS", "TYPE":
                sendLine("200 OK")
            case "CWD":
                stateLock.lock()
                cwdCount += 1
                let localCwdCount = cwdCount
                stateLock.unlock()
                if let dropIdx = dropWith421OnCWDIndex, localCwdCount == dropIdx {
                    sendLine("421 Connection timed out.")
                    keepOpen = false
                    return
                }
                if let dropIdx451 = dropWith451OnCWDIndex, localCwdCount == dropIdx451 {
                    sendLine("451 Another command is currently pending, please try again later.")
                    return
                }
                let expectedGBKDir = "/业务共享".data(using: encoding)!
                let expectedSpaceDir = Data("/网络空间安全学院/(2026-2027-1)-NN3022-01 网络安全攻防与逆向".utf8)
                if argBytes == Data("/".utf8) || argBytes == expectedGBKDir || argBytes == expectedSpaceDir {
                    stateLock.lock()
                    lastCWDRawBytes = argBytes
                    stateLock.unlock()
                    currentDirBytes = argBytes
                    sendLine("200 OK")
                } else {
                    sendLine("550 Directory not found")
                }
            case "PWD":
                stateLock.lock()
                pwdCount += 1
                stateLock.unlock()
                var resp = Data("257 \"".utf8)
                resp.append(currentDirBytes)
                resp.append(Data("\" is current directory\r\n".utf8))
                resp.withUnsafeBytes { _ = Darwin.send(clientFD, $0.baseAddress, resp.count, 0) }
            case "EPSV":
                sendLine("502 EPSV disabled in mock")
            case "PASV":
                if dataListenerFD >= 0 { Darwin.close(dataListenerFD) }
                if let (dFD, dPort) = try? makeBoundTCPListener() {
                    dataListenerFD = dFD
                    sendLine("227 Entering Passive Mode (0,0,0,0,\(dPort / 256),\(dPort % 256))")
                }
            case "MLSD":
                stateLock.lock()
                mlsdCount += 1
                lastMLSDArgBytes = argBytes
                stateLock.unlock()
                sendLine("150 Opening BINARY mode data connection for MLSD.")
                if dataListenerFD >= 0 {
                    let dfd = accept(dataListenerFD, nil, nil)
                    if dfd >= 0 {
                        let line = "type=file;size=42;modify=20261229080000; direct_file.txt\r\n"
                        let payload = Data(line.utf8)
                        payload.withUnsafeBytes { _ = Darwin.send(dfd, $0.baseAddress, payload.count, 0) }
                        Darwin.close(dfd)
                    }
                    Darwin.close(dataListenerFD)
                    dataListenerFD = -1
                }
                sendLine("226 Transfer complete")
            case "LIST":
                sendLine("150 Opening data connection")
                if dataListenerFD >= 0 {
                    let dfd = accept(dataListenerFD, nil, nil)
                    if dfd >= 0 {
                        let listing = "12-28-26  03:45PM                   25 第4版_文档.pptx\r\n"
                        let gbk = listing.data(using: encoding)!
                        gbk.withUnsafeBytes { _ = Darwin.send(dfd, $0.baseAddress, gbk.count, 0) }
                        Darwin.close(dfd)
                    }
                    Darwin.close(dataListenerFD)
                    dataListenerFD = -1
                }
                sendLine("226 Transfer complete")
            case "RETR":
                sendLine("150 Sending file")
                if dataListenerFD >= 0 {
                    let dfd = accept(dataListenerFD, nil, nil)
                    if dfd >= 0 {
                        samplePayload.withUnsafeBytes { _ = Darwin.send(dfd, $0.baseAddress, samplePayload.count, 0) }
                        Darwin.close(dfd)
                    }
                    Darwin.close(dataListenerFD)
                    dataListenerFD = -1
                }
                sendLine("226 Transfer complete")
            case "STOR":
                uploadedFileNameRawBytes = argBytes
                sendLine("150 Ready for upload")
                if dataListenerFD >= 0 {
                    let dfd = accept(dataListenerFD, nil, nil)
                    if dfd >= 0 {
                        var rec = Data()
                        var b = [UInt8](repeating: 0, count: 4096)
                        while true {
                            let k = recv(dfd, &b, b.count, 0)
                            if k <= 0 { break }
                            rec.append(contentsOf: b[0..<k])
                        }
                        uploadedPayload = rec
                        Darwin.close(dfd)
                    }
                    Darwin.close(dataListenerFD)
                    dataListenerFD = -1
                }
                sendLine("226 Transfer complete")
            case "SIZE":
                sendLine("213 \(uploadedPayload?.count ?? 0)")
            case "QUIT":
                sendLine("221 Bye")
                keepOpen = false
            default:
                sendLine("502 Not implemented")
            }
        }
    }
}

private final class ProgressBox: @unchecked Sendable {
    var events: [(Int64, Int64)] = []
}

private final class MockTFTPServer: @unchecked Sendable {
    let fd: Int32
    let port: UInt16
    let fixtureData = Data(repeating: 0x41, count: 2200)
    var receivedUpload = Data()
    private var running = true

    init() throws {
        let sockFD = socket(AF_INET, SOCK_DGRAM, 0)
        guard sockFD >= 0 else { throw POSIXError(.EIO) }
        var sin = sockaddr_in()
        sin.sin_family = sa_family_t(AF_INET)
        sin.sin_addr.s_addr = inet_addr("127.0.0.1")
        sin.sin_port = 0
        let b = withUnsafePointer(to: &sin) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(sockFD, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard b == 0 else { Darwin.close(sockFD); throw POSIXError(.EADDRINUSE) }
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        withUnsafeMutablePointer(to: &sin) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                _ = getsockname(sockFD, $0, &len)
            }
        }
        self.fd = sockFD
        self.port = UInt16(bigEndian: sin.sin_port)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            self?.serve()
        }
    }

    func stop() {
        running = false
        Darwin.close(fd)
    }

    private func serve() {
        var buf = [UInt8](repeating: 0, count: 4096)
        var clientAddr = sockaddr_storage()
        var addrLen = socklen_t(MemoryLayout<sockaddr_storage>.size)

        func send(_ data: Data) {
            data.withUnsafeBytes { raw in
                withUnsafePointer(to: &clientAddr) { p in
                    p.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        _ = sendto(fd, raw.baseAddress, data.count, 0, $0, addrLen)
                    }
                }
            }
        }

        var currentOp: UInt16 = 0
        let blkSize = 1024
        var txBlock: UInt16 = 1

        while running {
            addrLen = socklen_t(MemoryLayout<sockaddr_storage>.size)
            let n = recvfrom(fd, &buf, buf.count, 0, withUnsafeMutablePointer(to: &clientAddr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { $0 }
            }, &addrLen)
            if n <= 0 { break }
            let op = (UInt16(buf[0]) << 8) | UInt16(buf[1])
            if op == 1 {
                currentOp = 1
                txBlock = 1
                var oack = Data([0, 6])
                oack.append(contentsOf: "blksize".utf8); oack.append(0)
                oack.append(contentsOf: "1024".utf8); oack.append(0)
                send(oack)
            } else if op == 2 {
                currentOp = 2
                receivedUpload.removeAll()
                var oack = Data([0, 6])
                oack.append(contentsOf: "blksize".utf8); oack.append(0)
                oack.append(contentsOf: "1024".utf8); oack.append(0)
                send(oack)
            } else if op == 4 && currentOp == 1 {
                let start = Int(txBlock - 1) * blkSize
                if start <= fixtureData.count {
                    let end = min(start + blkSize, fixtureData.count)
                    let chunk = fixtureData[start..<end]
                    var pkt = Data([0, 3, UInt8(txBlock >> 8), UInt8(txBlock & 0xFF)])
                    pkt.append(chunk)
                    send(pkt)
                    txBlock += 1
                }
            } else if op == 3 && currentOp == 2 {
                let blk = (UInt16(buf[2]) << 8) | UInt16(buf[3])
                receivedUpload.append(contentsOf: buf[4..<n])
                send(Data([0, 4, UInt8(blk >> 8), UInt8(blk & 0xFF)]))
            }
        }
    }
}

private final class MockS3Server: @unchecked Sendable {
    let listenFD: Int32
    let port: UInt16
    var sawSigV4Header = false
    var putBody = Data()
    let largePayload = Data((0..<(128 * 1024)).map { UInt8($0 & 0xFF) })
    private let lock = NSLock()
    private var _rangeRequestCount = 0
    var rangeRequestCount: Int {
        lock.lock(); defer { lock.unlock() }
        return _rangeRequestCount
    }
    private var running = true

    init() throws {
        let (fd, p) = try makeBoundTCPListener()
        self.listenFD = fd
        self.port = p
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            self?.serve()
        }
    }

    func stop() {
        running = false
        Darwin.close(listenFD)
    }

    private func serve() {
        while running {
            let cfd = accept(listenFD, nil, nil)
            if cfd < 0 { break }
            var raw = Data()
            var buf = [UInt8](repeating: 0, count: 8192)
            let headerEnd = Data("\r\n\r\n".utf8)
            var contentLength = 0
            while true {
                let n = recv(cfd, &buf, buf.count, 0)
                if n <= 0 { break }
                raw.append(contentsOf: buf[0..<n])
                if let range = raw.range(of: headerEnd) {
                    let hdrStr = String(data: raw[raw.startIndex..<range.lowerBound], encoding: .utf8) ?? ""
                    for line in hdrStr.split(separator: "\r\n") {
                        if line.lowercased().hasPrefix("content-length:") {
                            contentLength = Int(line.split(separator: ":")[1].trimmingCharacters(in: .whitespaces)) ?? 0
                        }
                    }
                    let bodyLen = raw.count - raw.distance(from: raw.startIndex, to: range.upperBound)
                    if bodyLen >= contentLength { break }
                }
            }
            guard let range = raw.range(of: headerEnd) else { Darwin.close(cfd); continue }
            let hdrStr = String(data: raw[raw.startIndex..<range.lowerBound], encoding: .utf8) ?? ""
            let body = Data(raw[range.upperBound..<raw.endIndex])
            if hdrStr.contains("AWS4-HMAC-SHA256") { sawSigV4Header = true }

            let firstLine = hdrStr.split(separator: "\r\n").first.map(String.init) ?? ""
            var rangeHeader: String?
            for line in hdrStr.split(separator: "\r\n") {
                if line.lowercased().hasPrefix("range:") {
                    rangeHeader = line.split(separator: ":", maxSplits: 1)[1].trimmingCharacters(in: .whitespaces)
                }
            }

            let respBody: Data
            var statusLine = "HTTP/1.1 200 OK"
            var contentType = "application/xml"
            if firstLine.hasPrefix("GET /archive?") || firstLine.hasPrefix("GET /archive ") {
                let xml = """
                <?xml version="1.0" encoding="UTF-8"?>
                <ListBucketResult>
                  <CommonPrefixes><Prefix>docs/</Prefix></CommonPrefixes>
                  <Contents>
                    <Key>notes.txt</Key>
                    <Size>9</Size>
                    <LastModified>2026-12-28T08:00:00.000Z</LastModified>
                  </Contents>
                </ListBucketResult>
                """
                respBody = Data(xml.utf8)
            } else if firstLine.hasPrefix("GET /archive/notes.txt") {
                contentType = "text/plain"
                respBody = Data("Hello S3!".utf8)
            } else if firstLine.hasPrefix("GET /archive/large.bin") {
                contentType = "application/octet-stream"
                if let r = rangeHeader, r.hasPrefix("bytes=") {
                    let rawSpec = String(r.dropFirst("bytes=".count))
                    let parts = rawSpec.split(separator: "-", omittingEmptySubsequences: false)
                    if parts.count == 2, let start = Int(parts[0]), start >= 0, start < largePayload.count {
                        let end = parts[1].isEmpty ? (largePayload.count - 1) : (Int(parts[1]) ?? -1)
                        if start <= end, end < largePayload.count {
                            lock.lock(); _rangeRequestCount += 1; lock.unlock()
                            respBody = Data(largePayload[start...end])
                            statusLine = "HTTP/1.1 206 Partial Content"
                        } else {
                            respBody = largePayload
                        }
                    } else {
                        respBody = largePayload
                    }
                } else {
                    respBody = largePayload
                }
            } else if firstLine.hasPrefix("PUT /archive/hw.txt") {
                putBody = body
                respBody = Data()
            } else {
                respBody = Data()
            }

            let respHeader = "\(statusLine)\r\nContent-Type: \(contentType)\r\nContent-Length: \(respBody.count)\r\nConnection: close\r\n\r\n"
            let packet = Data(respHeader.utf8) + respBody
            packet.withUnsafeBytes { _ = Darwin.send(cfd, $0.baseAddress, packet.count, 0) }
            Darwin.close(cfd)
        }
    }
}
