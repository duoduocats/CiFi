import Foundation
import CryptoKit

// Every request, including an unexpected host or path, is intercepted locally.
private final class ReleaseFixture: URLProtocol {
    struct Response {
        var url: String
        var data: Data
        var finalURL: String?
        var status = 200
        var headers: [String: String] = [:]
    }
    private static let lock = NSLock()
    private static var pending = [Response]()

    static func expect(_ replies: [Response]) {
        lock.withLock {
            precondition(pending.isEmpty, "Previous release requests did not complete")
            pending = replies
        }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let reply = Self.lock.withLock { Self.pending.removeFirst() }
        precondition(request.httpMethod == "GET" && request.url?.absoluteString == reply.url)
        precondition(request.value(forHTTPHeaderField: "Authorization") == nil)
        precondition(request.value(forHTTPHeaderField: "Cookie") == nil)
        let response = HTTPURLResponse(url: URL(string: reply.finalURL ?? reply.url)!,
            statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: reply.headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: reply.data)
        client?.urlProtocolDidFinishLoading(self)
    }
}

func testUpdateReleases() async throws {
    let ordered = ["0.1.0-beta.2", "0.1.0-beta.10", "0.1.0", "0.1.1-beta.1", "0.1.1", "0.10.0", "1.0.0"]
    let versions = ordered.compactMap(ReleaseNumber.init)
    precondition(versions.count == ordered.count && versions.reversed().sorted() == versions)
    for invalid in ["", "v0.1.0", "1.2", "1.2.3.4", "01.2.3", "0.1.0-beta.0", "0.1.0-beta.01",
                    "0.1.0-beta.-1", "0.1.0-beta.2/x", "0.1.0-rc.1", "1.2.3\n", String(repeating:"9", count:60)+".0.1"] {
        precondition(ReleaseNumber(invalid) == nil)
    }

    typealias JSON = [String: Any]
    let api = "https://api.github.com/repos/duoduocats/CiFi/releases?per_page=100"
    let repo = "https://github.com/duoduocats/CiFi"
    let tag = "0.1.0-beta.10"
    let name = "CiFi-\(tag)-universal.dmg"
    let prefix = "\(repo)/releases/download/v\(tag)/"
    func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
    func asset(_ file: String, _ bytes: Data) -> JSON {
        ["name": file, "state":"uploaded", "size":bytes.count, "digest":"sha256:"+hash(bytes),
         "browser_download_url":prefix+file]
    }
    func release(_ version: String, assets: [JSON] = [], draft: Bool = false, beta: Bool? = nil) -> JSON {
        ["tag_name":"v"+version, "html_url":"\(repo)/releases/tag/v\(version)",
         "draft":draft, "prerelease":beta ?? version.contains("-beta."), "assets":assets]
    }
    func feed(_ entries: [JSON]) throws -> Data {
        try JSONSerialization.data(withJSONObject: entries)
    }
    func latest(_ rows: [JSON], after: String = "0.1.0-beta.2", beta: Bool = true) throws -> UpdateRelease? {
        try UpdateRelease.newest(in: feed(rows), currentVersion: after, includeBeta: beta)
    }

    let key = P256.Signing.PrivateKey()
    let publicKey = key.publicKey.x963Representation
    let image = Data("synthetic universal image".utf8)
    let checksum = Data("\(hash(image))  \(name)\n".utf8)
    let sig = try key.signature(for:checksum).derRepresentation
    let imageAsset = asset(name,image)
    let checksumAsset = asset(name+".sha256",checksum)
    let sigAsset = asset(name+".sig",sig)
    let files = [imageAsset,checksumAsset,sigAsset]
    let beta = release(tag, assets: files)
    var unrelated = release("7.0.0")
    unrelated["html_url"] = "https://github.com/other/CiFi/releases/tag/v7.0.0"
    let entries = [release("0.1.0"), unrelated, release("3.0.0",draft:true),
                   release("2.0.0",beta:true), release("2.1.0-beta.1",beta:false), release("1.2.0-beta.3")]
    let stable = try latest(entries,beta:false)
    let preview = try latest(entries)
    let stale = try latest([beta,release("0.1.0-beta.1")],after:tag)
    let optOut = try latest([beta],beta:false)
    precondition(stable?.version == "0.1.0" && preview?.version == "1.2.0-beta.3")
    precondition(stale == nil && optOut == nil)
    for url in ["https://release-assets.githubusercontent.com/data?fixture=1","https://objects.githubusercontent.com/a"] {
        precondition(GitHubUpdateClient.isAssetServer(URL(string:url)!))
    }
    for url in ["http://objects.githubusercontent.com/a","https://u@objects.githubusercontent.com/a",
                "https://objects.githubusercontent.com:8443/a","https://objects.githubusercontent.com.example.org/a",
                "https://api.github.com/a"] {
        precondition(!GitHubUpdateClient.isAssetServer(URL(string:url)!))
    }
    var malformed = [[imageAsset,checksumAsset],[imageAsset,sigAsset],[sigAsset,checksumAsset],files + [sigAsset]]
    for change in [["digest":"sha256:0"],["digest":"sha256:"+String(repeating:"g",count:64)],
                   ["state":"processing"],["browser_download_url": prefix+name+"?other=1"],
                   ["browser_download_url":"https://other.example/"+name],
                   ["browser_download_url":repo+"/releases/download/v0.1.0/"+name],
                   ["size":0],["size":32*1024*1024+1]] as [JSON] {
        malformed.append([imageAsset.merging(change) { _,v in v },checksumAsset,sigAsset])
    }
    for partial in malformed {
        let manual = try latest([release(tag,assets:partial)])
        precondition(manual?.version == tag && manual?.package == nil)
    }

    typealias Reply = ReleaseFixture.Response
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [ReleaseFixture.self]
    configuration.httpAdditionalHeaders = ["Authorization":"fixture", "Cookie":"fixture"]
    let client = GitHubUpdateClient(configuration:configuration, publicKey:publicKey)
    let list = Reply(url:api,data:try feed([beta]))
    let line = Reply(url:prefix+name+".sha256",data:checksum)
    let proof = Reply(url:prefix+name+".sig",data:sig)
    let dmg = Reply(url:prefix+name,data:image,finalURL:"https://release-assets.githubusercontent.com/asset")
    ReleaseFixture.expect([list,line,proof,dmg])
    guard let remote = try await client.latest(after:"0.1.0-beta.2",includeBeta:true),
          let package = remote.package else { preconditionFailure("No signed package") }
    let received = try await client.download(remote)
    precondition(received == image && remote.page.absoluteString == repo+"/releases/tag/v"+tag)

    // A changed digest cannot substitute for an independent publisher signature.
    let otherKey = P256.Signing.PrivateKey().publicKey.x963Representation
    do {
        try PackageVerifier.authenticate(package,checksum:checksum,signature:sig,publicKey:otherKey)
        preconditionFailure("Wrong publisher accepted")
    } catch UpdateError.signature {}
    let oldLine = Data("\(hash(image))  CiFi-0.1.0-beta.9-universal.dmg\n".utf8)
    let oldSig = try key.signature(for:oldLine).derRepresentation
    let replayFiles = [imageAsset,asset(name+".sha256",oldLine),asset(name+".sig",oldSig)]
    guard let replay = try latest([release(tag,assets:replayFiles)]) else { preconditionFailure() }
    ReleaseFixture.expect([Reply(url:line.url,data:oldLine),Reply(url:proof.url,data:oldSig)])
    do { _ = try await client.download(replay);preconditionFailure("Wrong filename accepted") }
    catch UpdateError.signature {}
    var altered = image
    altered[0] ^= 1
    ReleaseFixture.expect([line,proof,Reply(url:dmg.url,data:altered)])
    do { _ = try await client.download(remote);preconditionFailure("Modified image accepted") }
    catch UpdateError.signature {}
    ReleaseFixture.expect([line,Reply(url:proof.url,data:Data(sig.dropLast()))])
    do { _ = try await client.download(remote);preconditionFailure("Truncated signature accepted") }
    catch UpdateError.signature {}
    ReleaseFixture.expect([Reply(url:api,data:list.data,finalURL:"https://example.org/releases")])
    do { _ = try await client.latest(after:tag,includeBeta:true);preconditionFailure("Foreign final URL accepted") }
    catch UpdateError.invalid {}
    ReleaseFixture.expect([Reply(url:api,data:Data(),status:429,headers:["Retry-After":"120"])])
    do { _ = try await client.latest(after:tag,includeBeta:true);preconditionFailure("Rate limit ignored") }
    catch UpdateError.rateLimited(let retry) { precondition((110...125).contains(retry.timeIntervalSinceNow)) }
    ReleaseFixture.expect([])
    print("Passed: release order, channels, asset eligibility, isolated GitHub fetch, signature, tamper and replay rejection.")
}
