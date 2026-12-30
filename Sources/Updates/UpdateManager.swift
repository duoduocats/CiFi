import AppKit
import Combine

enum UpdateState: Equatable {
    case idle, checking, current, available, downloading, verifying, installing
    case failed(String), restored(String)
}

protocol UpdateApplying {
    func stage(_ image: Data, version: String, target: URL) async throws -> URL
    func discard(_ work: URL, target: URL)
    @MainActor func launch(_ work: URL, target: URL, background: Bool) throws
}

struct LocalUpdate: UpdateApplying {
    func stage(_ image: Data, version: String, target: URL) async throws -> URL {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("CiFi-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: dir) }
        let dmg = dir.appendingPathComponent("update.dmg")
        try image.write(to: dmg, options: .withoutOverwriting)
        return try await UpdateInstaller.stage(dmg: dmg, version: version, target: target)
    }

    func discard(_ work: URL, target: URL) { UpdateInstaller.discard(staged: work, target: target) }

    @MainActor func launch(_ work: URL, target: URL, background: Bool) throws {
        try UpdateInstaller.launch(staged: work, target: target, background: background)
        NSApp.terminate(nil)
    }
}

@MainActor final class UpdateManager: ObservableObject {
    private enum Key {
        static let checks = "updates.automatic"
        static let beta = "updates.beta"
        static let silent = "updates.silent"
        static let restored = "updates.restored"
        static let checked = "updates.checked"
        static let retry = "updates.notBefore"
        static let pending = "updates.pending"
    }

    @Published var automaticChecks: Bool {
        didSet {
            guard oldValue != automaticChecks else { return }
            defaults?.set(automaticChecks, forKey: Key.checks)
            if !automaticChecks { silentInstall = false }
            preferencesChanged()
        }
    }
    @Published var includeBeta: Bool {
        didSet {
            guard oldValue != includeBeta else { return }
            defaults?.set(includeBeta, forKey: Key.beta)
            preferencesChanged()
        }
    }
    @Published var silentInstall: Bool {
        didSet {
            defaults?.set(silentInstall && automaticChecks, forKey: Key.silent)
            if !silentInstall && backgroundInstall {
                cancelPending()
                schedule(after: Self.cadence)
            }
        }
    }
    @Published private(set) var state: UpdateState = .idle
    @Published private(set) var available: UpdateRelease?
    @Published private(set) var lastChecked: Date?
    let currentVersion: String
    private let defaults: UserDefaults?
    private let client: any ReleaseSource
    private let installer: any UpdateApplying
    private let target: URL
    private var operation: Task<Void, Never>?
    private var wakeup: Task<Void, Never>?
    private var started = false
    private var failures = 0
    private var backgroundInstall = false
    private var suspended = false
    private static let cadence: TimeInterval = 6 * 3600
    var mayRestart: (Bool) -> Bool = { _ in true }
    var working: Bool {
        switch state {
        case .checking, .downloading, .verifying, .installing: return true
        default: return false
        }
    }
    var canInstall: Bool {
        available?.package != nil && !target.path.hasPrefix("/Volumes/") &&
            !target.path.contains("/AppTranslocation/") && target.lastPathComponent == "CiFi.app"
    }

    init(preview: Bool = false, defaults: UserDefaults = .standard,
         version: String = Bundle.main.infoDictionary?["CiFiReleaseVersion"] as? String ?? "0.1.0-beta.7",
         target: URL = Bundle.main.bundleURL,
         client: any ReleaseSource = GitHubUpdateClient(), installer: any UpdateApplying = LocalUpdate()) {
        self.defaults = preview ? nil : defaults
        self.client = client
        self.installer = installer
        self.target = target
        currentVersion = version
        let auto = preview || (defaults.object(forKey: Key.checks) as? Bool ?? true)
        automaticChecks = auto
        includeBeta = !preview && defaults.bool(forKey: Key.beta)
        silentInstall = !preview && auto && defaults.bool(forKey: Key.silent)
        lastChecked = self.defaults?.object(forKey: Key.checked) as? Date
    }

    func start(restored: String? = nil) {
        guard !started, let defaults else { return }
        started = true
        if let restored {
            defaults.set(restored, forKey: Key.restored)
            silentInstall = false
            state = .restored(restored)
            schedule(after: Self.cadence)
            return
        }
        let next = lastChecked?.addingTimeInterval(Self.cadence).timeIntervalSinceNow ?? 0
        let hasPending = defaults.bool(forKey: Key.pending)
        schedule(after: hasPending ? 12 : max(12, min(Self.cadence, next)))
    }

    func resetPreferences() {
        guard state != .installing else { return }
        silentInstall = false
        includeBeta = false
        automaticChecks = true
    }

    func suspend() {
        suspended = true
        cancelPending()
    }

    func resume() {
        guard suspended else { return }
        suspended = false
        schedule(after: max(10, min(Self.cadence, lastChecked?.addingTimeInterval(Self.cadence).timeIntervalSinceNow ?? 0)))
    }

    func stop() {
        started = false
        cancelPending()
    }

    private func cancelPending() {
        wakeup?.cancel()
        wakeup = nil
        guard state != .installing else { return }
        operation?.cancel()
        operation = nil
        backgroundInstall = false
        if working { state = available == nil ? .idle : .available }
    }

    private func preferencesChanged() {
        guard state != .installing else { return }
        cancelPending()
        available = nil
        state = .idle
        defaults?.removeObject(forKey: Key.pending)
        schedule(after: 1)
    }

    private var retryDelay: TimeInterval {
        (defaults?.object(forKey: Key.retry) as? Date)?.timeIntervalSinceNow ?? 0
    }

    // At most one sleeping task. No polling while the Mac sleeps or checks are off.
    private func schedule(after interval: TimeInterval) {
        wakeup?.cancel()
        guard started && automaticChecks && !suspended else { return }
        let delay = max(1, interval, min(retryDelay, 86_400))
        wakeup = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delay), tolerance: .seconds(min(60, delay / 10))) }
            catch { return }
            self?.check(manual: false)
        }
    }

    func checkNow() { check(manual: true) }

    func check(manual: Bool) {
        guard !working, !suspended, manual || automaticChecks else { return }
        guard let defaults else { state = .current; return }
        guard retryDelay <= 0 else {
            state = .failed(L("GitHub 暂时限制了请求，请稍后重试。", "GitHub rate limit. Try again later."))
            schedule(after: retryDelay)
            return
        }
        wakeup?.cancel()
        state = .checking
        operation = Task { [weak self, client, currentVersion, includeBeta] in
            do {
                let result = try await client.latest(after: currentVersion, includeBeta: includeBeta)
                guard let self, !Task.isCancelled else { return }
                self.lastChecked = Date()
                defaults.set(self.lastChecked, forKey: Key.checked)
                defaults.removeObject(forKey: Key.retry)
                defaults.set(result != nil, forKey: Key.pending)
                self.available = result
                self.state = result == nil ? .current : .available
                self.operation = nil
                self.schedule(after: Self.cadence)
                if !manual, let result, self.canInstall, self.silentInstall,
                   defaults.string(forKey: Key.restored) != result.version {
                    self.install(background: true)
                } else {
                    self.failures = 0
                }
            } catch {
                guard !Task.isCancelled else { return }
                self?.failed(error)
            }
        }
    }

    func showRelease() {
        if let release = available, defaults != nil { NSWorkspace.shared.open(release.page) }
    }

    func install() { install(background: false) }

    private func install(background: Bool) {
        guard let release = available, canInstall, !working, defaults != nil, !suspended else { return }
        guard retryDelay <= 0 else { failed(UpdateError.rateLimited(Date().addingTimeInterval(retryDelay))); return }
        guard mayRestart(background) else {
            if background { schedule(after: 300) }
            else { state = .failed(L("请等待设备操作完成。", "Wait for the device operation to finish.")) }
            return
        }
        wakeup?.cancel()
        backgroundInstall = background
        state = .downloading
        operation = Task { [weak self, client, installer, target, currentVersion, includeBeta] in
            var staged: URL?
            defer { if let staged { installer.discard(staged, target: target) } }
            do {
                let image = try await client.download(release)
                try Task.checkCancellation()
                self?.state = .verifying
                let work = try await installer.stage(image, version: release.version, target: target)
                staged = work
                try Task.checkCancellation()
                // Do not swap in a withdrawn, superseded or re-uploaded asset.
                let fresh = try await client.latest(after: currentVersion, includeBeta: includeBeta)
                try Task.checkCancellation()
                guard fresh == release else { throw UpdateError.withdrawn }
                guard let self else { return }
                guard self.includeBeta == includeBeta, !background || (self.silentInstall && self.automaticChecks),
                      self.mayRestart(background) else {
                    self.state = .available
                    self.operation = nil
                    self.backgroundInstall = false
                    self.schedule(after: 300)
                    return
                }
                self.state = .installing
                self.defaults?.removeObject(forKey: Key.pending)
                try installer.launch(work, target: target, background: background)
                staged = nil
            } catch {
                guard !Task.isCancelled else { return }
                self?.failed(error)
            }
        }
    }

    private func failed(_ error: Error) {
        operation = nil
        backgroundInstall = false
        failures = min(failures + 1, 5)
        var retry = min(Self.cadence, 300 * pow(3, Double(failures - 1)))
        let message: String
        switch error {
        case UpdateError.rateLimited(let date):
            defaults?.set(date, forKey: Key.retry)
            message = L("GitHub 暂时限制了请求，请稍后重试。", "GitHub rate limit. Try again later.")
        case UpdateError.withdrawn:
            available = nil
            defaults?.removeObject(forKey: Key.pending)
            message = L("版本已变化，请重新检查。", "Release changed. Check again.")
        case UpdateError.invalid, UpdateError.signature, UpdateInstaller.Failure.invalidPackage:
            retry = Self.cadence
            defaults?.removeObject(forKey: Key.pending)
            available = nil
            message = L("更新包未通过验证，已保留当前版本。", "Verification failed. Your installed version is unchanged.")
        case UpdateInstaller.Failure.location:
            retry = Self.cadence
            message = L("请将 CiFi 移至可写的应用程序文件夹。", "Move CiFi to a writable Applications folder.")
        case UpdateInstaller.Failure.launching:
            message = L("无法启动安装程序，请重试。", "Could not start the installer. Try again.")
        default:
            message = L("无法获取更新，请检查网络后重试。", "Check your network and try again.")
        }
        state = .failed(message)
        schedule(after: retry)
    }
}
