import Foundation

/// Coordinates concurrent segmented multi-endpoint downloads across independent worker connections.
/// Keeps the main browsing connection completely idle and falls back cleanly on unsupported servers.
public enum MultiEndpointDownloader {
    public static func computeSegments(
        totalSize: Int64,
        endpointCount: Int,
        minBytesPerSegment: Int64 = 256 * 1024
    ) -> [(start: Int64, length: Int64)] {
        guard totalSize > 0 else { return [] }
        let safeMin = max(1, minBytesPerSegment)
        guard totalSize >= safeMin * 2 else { return [] }

        let desired = max(2, min(8, endpointCount))
        let maxPossible = Int(min(Int64(desired), totalSize / safeMin))
        guard maxPossible >= 2 else { return [] }

        let base = totalSize / Int64(maxPossible)
        var segments: [(start: Int64, length: Int64)] = []
        segments.reserveCapacity(maxPossible)
        var offset: Int64 = 0
        for i in 0..<maxPossible {
            let len = (i == maxPossible - 1) ? (totalSize - offset) : base
            segments.append((start: offset, length: len))
            offset += len
        }
        return segments
    }

    private final class ProgressAccumulator: @unchecked Sendable {
        private let lock = NSLock()
        private var perSegment: [Int64]
        private let totalBytes: Int64
        private let callback: ProgressCallback

        init(segmentCount: Int, totalBytes: Int64, callback: @escaping ProgressCallback) {
            self.perSegment = Array(repeating: 0, count: segmentCount)
            self.totalBytes = totalBytes
            self.callback = callback
        }

        func update(segmentIndex: Int, bytesDone: Int64) {
            lock.lock()
            perSegment[segmentIndex] = bytesDone
            let sum = perSegment.reduce(0, +)
            lock.unlock()
            callback(sum, totalBytes)
        }
    }

    public static func download(
        profile: ConnectionProfile,
        secret: String,
        timeoutSeconds: Int,
        item: RemoteItem,
        to localURL: URL,
        endpointCount: Int,
        minBytesPerSegment: Int64 = 256 * 1024,
        progress: @escaping ProgressCallback,
        log: @escaping LogCallback
    ) async throws -> (bytesReceived: Int64, usedEndpoints: Int) {
        let segments = computeSegments(
            totalSize: item.size,
            endpointCount: endpointCount,
            minBytesPerSegment: minBytesPerSegment
        )
        guard segments.count >= 2 else {
            throw YuanFTPError.notSupported("文件较小，无需分段多端点加速")
        }

        let dir = localURL.deletingLastPathComponent()
        let fm = FileManager.default
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)

        let stagingURL = localURL.appendingPathExtension("yuanpart-\(UUID().uuidString.prefix(6))")
        fm.createFile(atPath: stagingURL.path, contents: nil)
        guard let preAlloc = try? FileHandle(forWritingTo: stagingURL) else {
            throw YuanFTPError.ioError("无法创建多端点临时文件")
        }
        do {
            try preAlloc.truncate(atOffset: UInt64(item.size))
            try preAlloc.close()
        } catch {
            try? preAlloc.close()
            try? fm.removeItem(at: stagingURL)
            throw error
        }

        let accumulator = ProgressAccumulator(
            segmentCount: segments.count,
            totalBytes: item.size,
            callback: progress
        )

        log(.info, "启动多端点加速下载：\(item.name)（\(segments.count) 路并发连接）")

        do {
            let totalReceived = try await withThrowingTaskGroup(of: Int64.self) { group in
                for (index, seg) in segments.enumerated() {
                    group.addTask {
                        let worker = RemoteClientFactory.makeClient(profile: profile, timeoutSeconds: timeoutSeconds)
                        _ = try await worker.connect(secret: secret) { _, _ in }
                        do {
                            let received = try await worker.downloadRange(
                                item: item,
                                startOffset: seg.start,
                                length: seg.length,
                                to: stagingURL,
                                writeOffset: seg.start,
                                progress: { segDone in
                                    accumulator.update(segmentIndex: index, bytesDone: segDone)
                                },
                                log: log
                            )
                            await worker.disconnect()
                            return received
                        } catch {
                            await worker.disconnect()
                            throw error
                        }
                    }
                }
                var sum: Int64 = 0
                for try await partBytes in group {
                    sum += partBytes
                }
                return sum
            }

            guard totalReceived == item.size else {
                throw YuanFTPError.ioError("多端点校验字节不一致：收到 \(totalReceived) B，预期 \(item.size) B")
            }

            if fm.fileExists(atPath: localURL.path) {
                try fm.removeItem(at: localURL)
            }
            try fm.moveItem(at: stagingURL, to: localURL)
            if AppSettings.shared.preserveRemoteTimestamp, let mdate = item.modifiedAt {
                TimeCalibrator.applyModificationDate(mdate, toLocalURL: localURL)
            }
            return (totalReceived, segments.count)
        } catch {
            try? fm.removeItem(at: stagingURL)
            throw error
        }
    }
}
