import Foundation
import CryptoKit

/// CiFi accepts X.Y.Z and X.Y.Z-beta.N. A stable build supersedes every beta of that version.
struct ReleaseNumber: Comparable, Sendable {
    let parts: [Int]
    let beta: Int?

    init?(_ version: String) {
        guard version.utf8.count <= 48 else { return nil }
        let pair = version.components(separatedBy: "-beta.")
        func natural(_ text: String) -> Int? {
            guard let n = Int(text), n >= 0, String(n) == text else { return nil }
            return n
        }
        let numbers = pair[0].components(separatedBy: ".")
        parts = numbers.compactMap(natural)
        guard numbers.count == 3, parts.count == 3 else { return nil }
        if pair.count == 2, let value = natural(pair[1]), value > 0 {
            beta = value
        } else if pair.count == 1 {
            beta = nil
        } else { return nil }
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        if lhs.parts != rhs.parts { return lhs.parts.lexicographicallyPrecedes(rhs.parts) }
        guard let lhsBeta = lhs.beta else { return false }
        return rhs.beta.map { lhsBeta < $0 } ?? true
    }
}

struct UpdateRelease: Equatable, Sendable {
    static let repository = "https://github.com/duoduocats/CiFi"
    let version: String
    let package: Package?
    var page: URL { URL(string: Self.repository + "/releases/tag/v" + version)! }

    struct Package: Equatable, Sendable {
        let image, checksum, signature: Asset
    }

    struct Asset: Decodable, Equatable, Sendable {
        let name, state: String
        let size: Int
        let digest: String?
        let browserDownloadUrl: String
    }

    private struct Entry: Decodable {
        let tagName, htmlUrl: String
        let draft, prerelease: Bool
        let assets: [Asset]

        func verifiedPackage(for version: String) -> Package? {
            let basename = "CiFi-\(version)-universal.dmg"
            let prefix = UpdateRelease.repository + "/releases/download/v\(version)/"
            func asset(_ name: String, maxSize: Int) -> Asset? {
                let items = assets.filter { $0.name == name }
                guard items.count == 1, let first = items.first,
                      first.browserDownloadUrl == prefix + name,
                      first.state == "uploaded", (1...maxSize).contains(first.size),
                      let digest = first.digest, digest.hasPrefix("sha256:"),
                      digest.count == 71, digest.dropFirst(7).allSatisfy({ $0.isASCII && $0.isHexDigit })
                else { return nil }
                return first
            }
            guard let image = asset(basename, maxSize: 32 * 1024 * 1024),
                  let sum = asset(basename + ".sha256", maxSize: 256),
                  let signature = asset(basename + ".sig", maxSize: 96) else { return nil }
            return Package(image: image, checksum: sum, signature: signature)
        }
    }

    static func newest(in data: Data, currentVersion: String, includeBeta: Bool) throws -> Self? {
        guard let current = ReleaseNumber(currentVersion) else { throw UpdateError.invalid }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let entries = try? decoder.decode([Entry].self, from: data) else { throw UpdateError.invalid }
        var best: UpdateRelease?
        var highest = current
        for entry in entries where !entry.draft && entry.tagName.hasPrefix("v") {
            let value = String(entry.tagName.dropFirst())
            guard let number = ReleaseNumber(value), entry.prerelease == (number.beta != nil),
                  includeBeta || !entry.prerelease, number > highest,
                  entry.htmlUrl == repository + "/releases/tag/" + entry.tagName else { continue }
            highest = number
            best = Self(version: value, package: entry.verifiedPackage(for: value))
        }
        return best
    }
}

enum UpdateError: Error {
    case invalid, network, rateLimited(Date), signature, withdrawn
}

enum PackageVerifier {
    /// Check the GitHub asset metadata separately from the publisher's signing key.
    static func check(_ data: Data, asset: UpdateRelease.Asset) throws {
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard data.count == asset.size, "sha256:" + hash == asset.digest?.lowercased() else {
            throw UpdateError.signature
        }
    }

    static func authenticate(_ package: UpdateRelease.Package, checksum: Data, signature: Data,
                             publicKey: Data) throws {
        try check(checksum, asset: package.checksum)
        try check(signature, asset: package.signature)
        guard let digest = package.image.digest,
              Data("\(digest.dropFirst(7).lowercased())  \(package.image.name)\n".utf8) == checksum,
              let key = try? P256.Signing.PublicKey(x963Representation: publicKey),
              let proof = try? P256.Signing.ECDSASignature(derRepresentation: signature),
              key.isValidSignature(proof, for: checksum) else { throw UpdateError.signature }
    }
}
