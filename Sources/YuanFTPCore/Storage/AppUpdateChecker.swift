import Foundation

public struct GitHubReleaseInfo: Codable, Equatable, Sendable {
    public let tagName: String
    public let version: String
    public let title: String
    public let releaseNotes: String
    public let htmlURL: URL
    public let dmgDownloadURL: URL?
    public let publishedAt: Date?

    public init(
        tagName: String,
        version: String,
        title: String,
        releaseNotes: String,
        htmlURL: URL,
        dmgDownloadURL: URL? = nil,
        publishedAt: Date? = nil
    ) {
        self.tagName = tagName
        self.version = version
        self.title = title
        self.releaseNotes = releaseNotes
        self.htmlURL = htmlURL
        self.dmgDownloadURL = dmgDownloadURL
        self.publishedAt = publishedAt
    }
}

public enum UpdateCheckStatus: Equatable, Sendable {
    case idle
    case checking
    case upToDate(currentVersion: String, latestVersion: String, checkedAt: Date)
    case updateAvailable(currentVersion: String, release: GitHubReleaseInfo, checkedAt: Date)
    case failed(message: String, checkedAt: Date)
}

private struct GitHubReleaseAssetPayload: Decodable {
    let name: String
    let browserDownloadURL: String?

    enum CodingKeys: String, CodingKey {
        case name
        case browserDownloadURL = "browser_download_url"
    }
}

private struct GitHubReleasePayload: Decodable {
    let tagName: String
    let name: String?
    let body: String?
    let htmlURL: String
    let draft: Bool?
    let prerelease: Bool?
    let publishedAt: String?
    let assets: [GitHubReleaseAssetPayload]?

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case name
        case body
        case htmlURL = "html_url"
        case draft
        case prerelease
        case publishedAt = "published_at"
        case assets
    }
}

/// Read-only GitHub Releases update checker intended to be surfaced strictly inside Settings.
/// Sends zero personal, device, or telemetry data; caches results locally to avoid redundant requests.
@MainActor
public final class AppUpdateChecker: ObservableObject {
    nonisolated public static let githubRepoURL = URL(string: "https://github.com/qianyu0620/yuanftp")!
    nonisolated public static let releasesPageURL = URL(string: "https://github.com/qianyu0620/yuanftp/releases")!
    nonisolated public static let latestReleaseAPIURL = URL(string: "https://api.github.com/repos/qianyu0620/yuanftp/releases/latest")!
    nonisolated public static let fallbackReleasesListAPIURL = URL(string: "https://api.github.com/repos/qianyu0620/yuanftp/releases?per_page=1")!

    public static let shared = AppUpdateChecker()

    @Published public private(set) var status: UpdateCheckStatus = .idle

    private let defaults: UserDefaults
    private let latestAPIURL: URL
    private let fallbackListAPIURL: URL
    private let urlSession: URLSession
    private let cacheTTL: TimeInterval

    private enum Keys {
        static let cachedRelease = "yuanftp.update.cachedRelease"
        static let lastCheckedAt = "yuanftp.update.lastCheckedAt"
    }

    public init(
        defaults: UserDefaults = .standard,
        latestAPIURL: URL = AppUpdateChecker.latestReleaseAPIURL,
        fallbackListAPIURL: URL = AppUpdateChecker.fallbackReleasesListAPIURL,
        urlSession: URLSession = .shared,
        cacheTTL: TimeInterval = 6 * 3600
    ) {
        self.defaults = defaults
        self.latestAPIURL = latestAPIURL
        self.fallbackListAPIURL = fallbackListAPIURL
        self.urlSession = urlSession
        self.cacheTTL = cacheTTL
    }

    // MARK: - Version Parsing & Comparison

    nonisolated public static func normalizeVersion(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("v") || s.hasPrefix("V") {
            s.removeFirst()
        }
        if let plusIdx = s.firstIndex(of: "+") {
            s = String(s[..<plusIdx])
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    nonisolated public static func isVersion(_ remote: String, newerThan local: String) -> Bool {
        let rNorm = normalizeVersion(remote)
        let lNorm = normalizeVersion(local)
        guard !rNorm.isEmpty, !lNorm.isEmpty else { return false }

        let rParts = splitPrerelease(rNorm)
        let lParts = splitPrerelease(lNorm)

        let rNums = parseCoreNumbers(rParts.core)
        let lNums = parseCoreNumbers(lParts.core)
        let count = max(rNums.count, lNums.count)
        for i in 0..<count {
            let rv = i < rNums.count ? rNums[i] : 0
            let lv = i < lNums.count ? lNums[i] : 0
            if rv != lv {
                return rv > lv
            }
        }

        // Same numeric core: stable release is strictly newer than a prerelease.
        switch (rParts.prerelease, lParts.prerelease) {
        case (nil, nil):
            return false
        case (nil, .some):
            return true
        case (.some, nil):
            return false
        case (let rp?, let lp?):
            return rp.localizedStandardCompare(lp) == .orderedDescending
        }
    }

    nonisolated private static func splitPrerelease(_ version: String) -> (core: String, prerelease: String?) {
        if let dash = version.firstIndex(of: "-") {
            let core = String(version[..<dash])
            let pre = String(version[version.index(after: dash)...])
            return (core, pre.isEmpty ? nil : pre)
        }
        return (version, nil)
    }

    nonisolated private static func parseCoreNumbers(_ core: String) -> [Int] {
        core.split(separator: ".").map { segment in
            let digits = segment.prefix { $0.isNumber }
            return Int(digits) ?? 0
        }
    }

    // MARK: - GitHub API JSON Parsing

    nonisolated public static func parseReleaseJSON(_ data: Data) -> GitHubReleaseInfo? {
        let decoder = JSONDecoder()
        let isoFrac = ISO8601DateFormatter()
        isoFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let isoPlain = ISO8601DateFormatter()
        isoPlain.formatOptions = [.withInternetDateTime]

        func mapPayload(_ p: GitHubReleasePayload) -> GitHubReleaseInfo? {
            if p.draft == true { return nil }
            guard let pageURL = URL(string: p.htmlURL) else { return nil }
            let dmgAsset = p.assets?.first {
                $0.name.lowercased().hasSuffix(".dmg") && ($0.browserDownloadURL?.isEmpty == false)
            }
            let dmgURL = dmgAsset?.browserDownloadURL.flatMap { URL(string: $0) }
            let published: Date? = p.publishedAt.flatMap { isoFrac.date(from: $0) ?? isoPlain.date(from: $0) }
            let version = normalizeVersion(p.tagName)
            guard !version.isEmpty else { return nil }
            let title = (p.name?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? p.tagName
            return GitHubReleaseInfo(
                tagName: p.tagName,
                version: version,
                title: title,
                releaseNotes: p.body ?? "",
                htmlURL: pageURL,
                dmgDownloadURL: dmgURL,
                publishedAt: published
            )
        }

        if let single = try? decoder.decode(GitHubReleasePayload.self, from: data),
           let info = mapPayload(single) {
            return info
        }
        if let list = try? decoder.decode([GitHubReleasePayload].self, from: data) {
            for item in list {
                if let info = mapPayload(item) {
                    return info
                }
            }
        }
        return nil
    }

    // MARK: - Checking & Caching

    public func checkIfNeeded(currentVersion: String, force: Bool = false) async {
        if case .checking = status { return }
        let normalizedCurrent = Self.normalizeVersion(currentVersion)

        let cached = loadCache()
        if !force, let cached, Date().timeIntervalSince(cached.checkedAt) < cacheTTL {
            applyStatus(currentVersion: normalizedCurrent, release: cached.release, checkedAt: cached.checkedAt)
            return
        }

        status = .checking
        do {
            let release = try await fetchLatestRelease(userAgentVersion: normalizedCurrent)
            let now = Date()
            saveCache(release: release, checkedAt: now)
            applyStatus(currentVersion: normalizedCurrent, release: release, checkedAt: now)
        } catch {
            if !force, let cached {
                applyStatus(currentVersion: normalizedCurrent, release: cached.release, checkedAt: cached.checkedAt)
            } else {
                status = .failed(message: error.localizedDescription, checkedAt: Date())
            }
        }
    }

    private func applyStatus(currentVersion: String, release: GitHubReleaseInfo, checkedAt: Date) {
        if Self.isVersion(release.version, newerThan: currentVersion) {
            status = .updateAvailable(currentVersion: currentVersion, release: release, checkedAt: checkedAt)
        } else {
            status = .upToDate(currentVersion: currentVersion, latestVersion: release.version, checkedAt: checkedAt)
        }
    }

    private func fetchLatestRelease(userAgentVersion: String) async throws -> GitHubReleaseInfo {
        let (data, httpResp) = try await performGET(url: latestAPIURL, userAgentVersion: userAgentVersion)
        if httpResp.statusCode == 404 {
            let (fallbackData, fallbackResp) = try await performGET(url: fallbackListAPIURL, userAgentVersion: userAgentVersion)
            guard (200...299).contains(fallbackResp.statusCode) else {
                throw makeHTTPError(statusCode: fallbackResp.statusCode)
            }
            guard let info = Self.parseReleaseJSON(fallbackData) else {
                throw makeParseError()
            }
            return info
        }
        guard (200...299).contains(httpResp.statusCode) else {
            throw makeHTTPError(statusCode: httpResp.statusCode)
        }
        guard let info = Self.parseReleaseJSON(data) else {
            throw makeParseError()
        }
        return info
    }

    private func performGET(url: URL, userAgentVersion: String) async throws -> (Data, HTTPURLResponse) {
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        req.httpMethod = "GET"
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("YuanFTP/\(userAgentVersion)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await urlSession.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw NSError(domain: "YuanFTP.Update", code: -1, userInfo: [NSLocalizedDescriptionKey: "Invalid HTTP response"])
        }
        return (data, http)
    }

    private func makeHTTPError(statusCode: Int) -> NSError {
        NSError(domain: "YuanFTP.Update", code: statusCode, userInfo: [NSLocalizedDescriptionKey: "HTTP \(statusCode)"])
    }

    private func makeParseError() -> NSError {
        NSError(domain: "YuanFTP.Update", code: -2, userInfo: [NSLocalizedDescriptionKey: "Invalid release response"])
    }

    private func loadCache() -> (release: GitHubReleaseInfo, checkedAt: Date)? {
        guard let data = defaults.data(forKey: Keys.cachedRelease),
              let checkedTimestamp = defaults.object(forKey: Keys.lastCheckedAt) as? TimeInterval else {
            return nil
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let release = try? decoder.decode(GitHubReleaseInfo.self, from: data) else {
            return nil
        }
        return (release, Date(timeIntervalSince1970: checkedTimestamp))
    }

    private func saveCache(release: GitHubReleaseInfo, checkedAt: Date) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(release) {
            defaults.set(data, forKey: Keys.cachedRelease)
            defaults.set(checkedAt.timeIntervalSince1970, forKey: Keys.lastCheckedAt)
        }
    }
}
