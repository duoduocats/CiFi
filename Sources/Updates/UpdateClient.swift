import Foundation

protocol ReleaseSource: Sendable {
    func latest(after: String, includeBeta: Bool) async throws -> UpdateRelease?
    func download(_ release: UpdateRelease) async throws -> Data
}

/// This client is deliberately independent of the hotspot transport and its login session.
final class GitHubUpdateClient: ReleaseSource, Sendable {
    private static let api = URL(string: "https://api.github.com/repos/duoduocats/CiFi/releases?per_page=100")!
    private let publicKey: Data
    private let session: URLSession

    init(configuration: URLSessionConfiguration = .ephemeral,
         publicKey: Data = Data(base64Encoded: Bundle.main.infoDictionary?["CiFiUpdatePublicKey"] as? String ?? "") ?? Data()) {
        self.publicKey = publicKey
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 25
        configuration.timeoutIntervalForResource = 240
        configuration.httpMaximumConnectionsPerHost = 1
        configuration.httpAdditionalHeaders = ["User-Agent": "CiFi-macOS"]
        session = URLSession(configuration: configuration, delegate: Redirects(), delegateQueue: nil)
    }

    deinit { session.invalidateAndCancel() }

    private final class Redirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            guard task.originalRequest?.url?.host == "github.com", let url = request.url,
                  GitHubUpdateClient.isAssetServer(url), request.httpMethod == "GET" else {
                return completionHandler(nil)
            }
            completionHandler(request)
        }
    }

    static func isAssetServer(_ url: URL) -> Bool {
        url.scheme == "https" && url.user == nil && url.password == nil &&
        (url.port == nil || url.port == 443) &&
        ["release-assets.githubusercontent.com", "objects.githubusercontent.com"].contains(url.host ?? "")
    }

    func latest(after: String, includeBeta: Bool) async throws -> UpdateRelease? {
        let data = try await fetch(Self.api, limit: 3_000_000)
        return try UpdateRelease.newest(in: data, currentVersion: after, includeBeta: includeBeta)
    }

    func download(_ release: UpdateRelease) async throws -> Data {
        guard let package = release.package, ReleaseNumber(release.version) != nil else { throw UpdateError.invalid }
        func read(_ asset: UpdateRelease.Asset) async throws -> Data {
            let expected = "\(UpdateRelease.repository)/releases/download/v\(release.version)/\(asset.name)"
            guard asset.browserDownloadUrl == expected, let url = URL(string: expected) else {
                throw UpdateError.invalid
            }
            return try await fetch(url, limit: asset.size)
        }
        // The maintainer signs the checksum AND the exact versioned filename.
        let checksum = try await read(package.checksum)
        let signature = try await read(package.signature)
        try PackageVerifier.authenticate(package, checksum: checksum, signature: signature, publicKey: publicKey)
        let image = try await read(package.image)
        try PackageVerifier.check(image, asset: package.image)
        return image
    }

    private func fetch(_ url: URL, limit: Int) async throws -> Data {
        try Task.checkCancellation()
        var request = URLRequest(url: url)
        if url == Self.api {
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        }
        let (stream, response) = try await session.bytes(for: request)
        defer { stream.task.cancel() }
        guard let http = response as? HTTPURLResponse, let final = http.url,
              final == url || (url != Self.api && Self.isAssetServer(final)) else { throw UpdateError.invalid }
        if [403,429,503].contains(http.statusCode) {
            let seconds = http.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init)
            let reset = http.value(forHTTPHeaderField: "X-RateLimit-Reset").flatMap(TimeInterval.init)
            let now = Date()
            let delay = max(seconds ?? 0, (reset ?? 0) - now.timeIntervalSince1970)
            if delay.isFinite, delay > 0 {
                throw UpdateError.rateLimited(now.addingTimeInterval(min(delay, 86_400)))
            }
        }
        guard http.statusCode == 200 else { throw UpdateError.network }
        guard response.expectedContentLength <= Int64(limit) else { throw UpdateError.invalid }
        var bytes = Data()
        bytes.reserveCapacity(min(limit, 256 * 1024))
        for try await byte in stream {
            guard bytes.count < limit else { throw UpdateError.invalid }
            bytes.append(byte)
        }
        try Task.checkCancellation()
        return bytes
    }
}
