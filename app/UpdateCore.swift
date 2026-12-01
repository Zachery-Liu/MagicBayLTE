// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

struct ReleaseVersion: Equatable, Comparable, CustomStringConvertible {
    let numbers: [Int]
    var description: String { numbers.map(String.init).joined(separator:".") }
    init?(_ value: String) {
        guard value.count <= 80 else { return nil }
        let text = value.hasPrefix("v") ? String(value.dropFirst()) : value
        let parts = text.split(separator:"+",omittingEmptySubsequences:false)
        guard parts.count <= 2 else { return nil }
        if parts.count == 2 {
            guard !parts[1].isEmpty, parts[1].split(separator:".",omittingEmptySubsequences:false)
                .allSatisfy({ !$0.isEmpty && $0.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 } }) else { return nil }
        }
        let components = parts[0].split(separator:".",omittingEmptySubsequences:false)
        guard components.count == 3, components.allSatisfy({
            !$0.isEmpty && $0.count <= 9 && $0.utf8.allSatisfy { (48...57).contains($0) } &&
            ($0.count == 1 || $0.first != "0")
        }) else { return nil }
        numbers = components.map { Int($0)! }
    }
    static func < (a: Self, b: Self) -> Bool { a.numbers.lexicographicallyPrecedes(b.numbers) }
}

struct UpdateRelease: Equatable {
    let version: ReleaseVersion
    let page: URL
    let package: URL?
    let notes: String
}

enum ReleaseError: LocalizedError {
    case invalid, http(Int), limited, tooLarge
    var errorDescription: String? {
        switch self {
        case .invalid: return "发行信息格式不正确，请稍后重试或查看 GitHub。"
        case .http(let code): return "GitHub 暂时无法提供发行信息（HTTP \(code)）。"
        case .limited: return "GitHub 请求次数已达上限，请稍后再试。"
        case .tooLarge: return "发行信息过大，请到 GitHub 查看。"
        }
    }
}

enum UpdatePolicy {
    static let interval: TimeInterval = 24 * 60 * 60
    static func isDue(enabled: Bool, lastAttempt: Date?, now: Date = Date()) -> Bool {
        guard enabled else { return false }
        guard let last = lastAttempt else { return true }
        let age = now.timeIntervalSince(last)
        return age >= interval || age < -60  // Recover if the clock was corrected backwards.
    }
}

struct ReleaseClient {
    static let repository = "Zachery-Liu/MagicBayLTE"
    static let releasesPage = URL(string:"https://github.com/\(repository)/releases")!
    static let endpoint = URL(string:"https://api.github.com/repos/\(repository)/releases/latest")!
    let session: URLSession
    let currentVersion: String

    init(currentVersion: String, session: URLSession? = nil) {
        self.currentVersion = currentVersion
        if let session = session { self.session = session }
        else {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 12
            config.timeoutIntervalForResource = 20
            config.httpCookieStorage = nil
            config.urlCredentialStorage = nil
            config.httpShouldSetCookies = false
            self.session = URLSession(configuration:config)
        }
    }

    private struct Asset: Decodable {
        let name: String
        let browser_download_url: String
        let state: String
    }
    private struct Release: Decodable {
        let tag_name: String
        let html_url: String
        let body: String?
        let draft: Bool
        let prerelease: Bool
        let assets: [Asset]
    }
    static func githubURL(_ value: String, path: String) -> URL? {
        guard let c = URLComponents(string:value), c.scheme == "https", c.host?.lowercased() == "github.com",
              c.user == nil, c.password == nil, c.port == nil, c.query == nil, c.fragment == nil,
              c.path == path else { return nil }
        return c.url
    }
    static func decode(_ data: Data) throws -> UpdateRelease {
        guard data.count <= 1_048_576 else { throw ReleaseError.tooLarge }
        let value: Release
        do { value = try JSONDecoder().decode(Release.self,from:data) }
        catch { throw ReleaseError.invalid }
        guard !value.draft, !value.prerelease, let version = ReleaseVersion(value.tag_name),
              let page = githubURL(value.html_url,path:"/\(repository)/releases/tag/\(value.tag_name)")
        else { throw ReleaseError.invalid }
        let name = "MagicBayLTE-\(version)-macOS-Intel.pkg"
        let package = value.assets.first { $0.name == name && $0.state == "uploaded" }.flatMap {
            githubURL($0.browser_download_url,path:"/\(repository)/releases/download/\(value.tag_name)/\(name)")
        }
        let notes = String((value.body ?? "").trimmingCharacters(in:.whitespacesAndNewlines).prefix(32_768))
        return UpdateRelease(version:version,page:page,package:package,notes:notes)
    }

    struct Response {
        let release: UpdateRelease?
        let data: Data?
        let etag: String?
    }
    func check(cached: Data?, etag: String?) async throws -> Response {
        var request = URLRequest(url:Self.endpoint,cachePolicy:.reloadIgnoringLocalCacheData)
        request.setValue("application/vnd.github+json",forHTTPHeaderField:"Accept")
        request.setValue("MagicBayLTE/\(currentVersion)",forHTTPHeaderField:"User-Agent")
        if let data = cached, (try? Self.decode(data)) != nil, let etag = etag,
           etag.count <= 256, !etag.contains("\r"), !etag.contains("\n") {
            request.setValue(etag,forHTTPHeaderField:"If-None-Match")
        }
        let (data, response) = try await session.data(for:request)
        guard let http = response as? HTTPURLResponse, http.url == Self.endpoint else { throw ReleaseError.invalid }
        switch http.statusCode {
        case 200:
            return Response(release:try Self.decode(data),data:data,etag:http.value(forHTTPHeaderField:"ETag"))
        case 304:
            guard request.value(forHTTPHeaderField:"If-None-Match") != nil, let data = cached else { throw ReleaseError.invalid }
            return Response(release:try Self.decode(data),data:data,etag:etag)
        case 404: return Response(release:nil,data:nil,etag:nil)
        case 403, 429: throw ReleaseError.limited
        default: throw ReleaseError.http(http.statusCode)
        }
    }
}
