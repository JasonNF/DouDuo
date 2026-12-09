import Foundation

struct DDUpdate: Equatable, Identifiable {
    let version: String
    let build: Int?
    let tag: String
    let notes: String

    var id: String { tag }
    var display: String { build.map { "\(version)（\($0)）" } ?? version }
    var pageURL: URL { DDUpdateChecker.releasesURL.appendingPathComponent("tag").appendingPathComponent(tag) }
}

enum DDUpdateChecker {
    static let repo = "JasonNF/DouDuo"
    static let repoURL = URL(string: "https://github.com/\(repo)")!
    static let releasesURL = repoURL.appendingPathComponent("releases")
    static let currentVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    static let currentBuild = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"

    enum Failure: LocalizedError {
        case network, noRelease, invalidRelease

        var errorDescription: String? {
            switch self {
            case .network: "无法连接 GitHub，请稍后重试"
            case .noRelease: "仓库暂无正式版"
            case .invalidRelease: "无法识别发布版本"
            }
        }
    }

    private struct Release: Decodable {
        let tag_name: String
        let body: String?
        let draft: Bool
        let prerelease: Bool
    }

    // 同一版本可用 v1.2.3-build54 区分不同 IPA 构建。
    static func parseRelease(_ data: Data) throws -> DDUpdate {
        guard let release = try? JSONDecoder().decode(Release.self, from: data) else { throw Failure.invalidRelease }
        guard !release.draft, !release.prerelease else { throw Failure.noRelease }
        let tag = release.tag_name
        let raw = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        let parts = raw.components(separatedBy: "-build")
        let version = parts[0]
        let digits = version.split(separator: ".", omittingEmptySubsequences: false)
        guard (2...3).contains(digits.count), digits.allSatisfy({ UInt($0) != nil && $0.allSatisfy(\.isNumber) }),
              parts.count <= 2 else { throw Failure.invalidRelease }
        var build: Int?
        if parts.count == 2 {
            guard let number = Int(parts[1]), number > 0, parts[1].allSatisfy(\.isNumber) else { throw Failure.invalidRelease }
            build = number
        }
        return DDUpdate(version: version, build: build, tag: tag, notes: release.body ?? "")
    }

    static func isNewer(_ remote: DDUpdate, than version: String = currentVersion, build: String = currentBuild) -> Bool {
        let lhs = remote.version.split(separator: ".").compactMap { UInt($0) }
        let rhs = version.split(separator: ".").compactMap { UInt($0) }
        for i in 0..<max(lhs.count, rhs.count) {
            let a = i < lhs.count ? lhs[i] : 0
            let b = i < rhs.count ? rhs[i] : 0
            if a != b { return a > b }
        }
        guard let number = remote.build, let local = Int(build) else { return false }
        return number > local
    }

    static func latest() async throws -> DDUpdate {
        #if DEBUG
        if ProcessInfo.processInfo.environment["DOUDUO_FAKEUPDATE"] == "1" {
            return DDUpdate(version: "9.9.9", build: nil, tag: "v9.9.9", notes: "## 新功能\n- 测试版更新说明")
        }
        #endif
        return try await release("latest")
    }

    static func release(_ path: String) async throws -> DDUpdate {
        let url = URL(string: "https://api.github.com/repos/\(repo)/releases/\(path)")!
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        request.setValue("DouDuo-iOS", forHTTPHeaderField: "User-Agent")
        request.httpShouldHandleCookies = false
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse, http.url == url else { throw Failure.network }
        if http.statusCode == 404 { throw Failure.noRelease }
        guard http.statusCode == 200 else { throw Failure.network }
        return try parseRelease(data)
    }
}
