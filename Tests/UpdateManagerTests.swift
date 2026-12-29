import Foundation

private final class UpdateDefaults: UserDefaults {
    private var storage: [String: Any] = [:]
    override func object(forKey key: String) -> Any? { storage[key] }
    override func set(_ value: Any?, forKey key: String) { storage[key] = value }
    override func removeObject(forKey key: String) { storage[key] = nil }
    override func bool(forKey key: String) -> Bool { storage[key] as? Bool ?? false }
    override func string(forKey key: String) -> String? { storage[key] as? String }
}

private actor Catalog: ReleaseSource {
    private(set) var channels: [Bool] = []
    var results: [Result<UpdateRelease?, Error>]
    var failNextDownload = false

    init(_ results: [Result<UpdateRelease?, Error>]) { self.results = results }
    func failOnce() { failNextDownload = true }

    func latest(after: String, includeBeta: Bool) async throws -> UpdateRelease? {
        channels.append(includeBeta)
        return try results.removeFirst().get()
    }

    func download(_ release: UpdateRelease) async throws -> Data {
        if failNextDownload { failNextDownload = false; throw UpdateError.network }
        return Data([1,2,3])
    }
}

private final class InstallRecorder: UpdateApplying {
    var launches = [Bool]()
    var discarded = false
    var fail = false
    func stage(_ image: Data, version: String, target: URL) async throws -> URL {
        precondition(image == Data([1,2,3]) && version == "0.1.0-beta.3")
        return target.deletingLastPathComponent()
    }
    func discard(_ work: URL, target: URL) { discarded = true }
    @MainActor func launch(_ work: URL, target: URL, background: Bool) throws {
        if fail { throw UpdateInstaller.Failure.launching }
        launches.append(background)
    }
}

@MainActor func testUpdateManager() async throws {
    let dummy = UpdateRelease.Asset(name: "unused", state: "uploaded", size: 3, digest: nil, browserDownloadUrl: "")
    let offer = UpdateRelease(version:"0.1.0-beta.3", package:.init(image:dummy, checksum:dummy, signature:dummy))
    let target = URL(fileURLWithPath: "/isolated-test/CiFi.app")
    func settle(_ updater: UpdateManager) async throws {
        for _ in 0..<300 {
            if !updater.working || updater.state == .installing { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        preconditionFailure("Update operation was left pending")
    }

    let defaults = UpdateDefaults()
    let manual = Catalog([.success(offer), .success(offer)])
    let first = InstallRecorder()
    let manager = UpdateManager(defaults:defaults, target:target, client:manual, installer:first)
    precondition(manager.automaticChecks && !manager.silentInstall && !manager.includeBeta)
    manager.includeBeta = true
    manager.silentInstall = true
    manager.checkNow()
    manager.checkNow()
    try await settle(manager)
    precondition(manager.available == offer && manager.lastChecked != nil && first.launches.isEmpty)
    manager.install()
    try await settle(manager)
    precondition(first.launches == [false] && !first.discarded)
    let channels = await manual.channels
    precondition(channels == [true,true], "One check plus one post-download revalidation")
    let reloaded = UpdateManager(defaults:defaults, target:target, client:manual, installer:first)
    precondition(reloaded.silentInstall && reloaded.includeBeta && reloaded.lastChecked != nil)
    reloaded.automaticChecks = false
    reloaded.check(manual:false)
    precondition(!reloaded.working && !reloaded.silentInstall)
    reloaded.resetPreferences()
    precondition(reloaded.automaticChecks && !reloaded.includeBeta && !reloaded.silentInstall)

    let automatic = Catalog([.success(offer),.success(offer),.success(offer),.success(offer)])
    let second = InstallRecorder()
    let auto = UpdateManager(defaults:UpdateDefaults(), target:target, client:automatic, installer:second)
    auto.includeBeta = true
    auto.silentInstall = true
    auto.mayRestart = { _ in false }
    auto.check(manual:false)
    try await settle(auto)
    precondition(auto.state == .available && second.launches.isEmpty)
    auto.mayRestart = { _ in true }
    await automatic.failOnce()
    auto.check(manual:false)
    try await settle(auto)
    guard case .failed = auto.state else { preconditionFailure("Must report offline download") }
    auto.check(manual:false)
    try await settle(auto)
    precondition(second.launches == [true], "Transient network failure must not block the same release")

    let revoked = Catalog([.success(offer),.success(nil)])
    let third = InstallRecorder()
    let changed = UpdateManager(defaults:UpdateDefaults(), target:target, client:revoked, installer:third)
    changed.includeBeta = true
    changed.checkNow()
    try await settle(changed)
    changed.install()
    try await settle(changed)
    precondition(changed.available == nil && third.launches.isEmpty && third.discarded)

    let afterRollback = Catalog([.success(offer)])
    let fourth = InstallRecorder()
    let restored = UpdateManager(defaults:UpdateDefaults(), target:target, client:afterRollback, installer:fourth)
    restored.includeBeta = true
    restored.silentInstall = true
    restored.start(restored:offer.version)
    precondition(restored.state == .restored(offer.version) && !restored.silentInstall)
    restored.silentInstall = true
    restored.check(manual:false)
    try await settle(restored)
    precondition(restored.state == .available && fourth.launches.isEmpty)
    restored.includeBeta = false
    precondition(restored.available == nil)
    restored.stop()

    let limited = Catalog([.failure(UpdateError.rateLimited(Date().addingTimeInterval(75)))])
    let throttled = UpdateManager(defaults:UpdateDefaults(),target:target,client:limited,installer:fourth)
    throttled.suspend()
    throttled.checkNow()
    precondition(!throttled.working)
    throttled.resume()
    throttled.checkNow()
    try await settle(throttled)
    throttled.checkNow()
    let requests = await limited.channels
    precondition(requests == [false], "Never retry early or query while sleeping")
    let offline = UpdateManager(preview:true, target:target, client:limited, installer:fourth)
    offline.checkNow()
    precondition(offline.state == .current && !offline.working)
    print("Update manager passed: settings, coalescing, stale release, manual/silent, retry, rollback, sleep, rate limit, preview isolation")
}
