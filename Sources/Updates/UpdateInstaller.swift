import Foundation
import CryptoKit
import Darwin

/// Receives a DMG verified by the download layer. No paths supplied by
/// release metadata or command line are accepted as installation targets.
enum UpdateInstaller {
    enum Failure: Error { case location, invalidPackage, launching }

    private struct Plan: Codable, Sendable {
        let id: UUID
        let token: UUID
        let ownerPID: Int32
        let version: String
        let oldSeal: Data
        let newSeal: Data
        var background = false
    }

    // A handoff must consume a plan created by this running app, not a file
    // that someone happened to put in a staging directory.
    private final class Registry: @unchecked Sendable {
        private let lock = NSLock()
        private var pending: [String: Plan] = [:]
        func record(_ plan: Plan, at work: URL) { lock.withLock { pending[work.path] = plan } }
        func take(_ work: URL, target: URL) -> Plan? {
            lock.withLock {
                guard let plan = pending[work.path],
                      UpdateHealth.directory(for: plan.id, target: target).path == work.path else { return nil }
                return pending.removeValue(forKey: work.path)
            }
        }
    }

    private static let registry = Registry()
    private static let fm = FileManager.default
    private static let executable = "Contents/MacOS/CiFi"
    private static let application = "CiFi.app"

    private static func command(_ program: String, _ args: [String]) throws {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: program)
        task.arguments = args
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        try task.run()
        let timeout = DispatchWorkItem { if task.isRunning { task.terminate() } }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 75, execute: timeout)
        task.waitUntilExit()
        timeout.cancel()
        guard task.terminationStatus == 0 else { throw Failure.invalidPackage }
    }

    /// Bind every byte and filename of the checked tree to the swap. Reject
    /// escaping links, special files and unexpectedly large payloads.
    private static func seal(_ app: URL) throws -> Data {
        guard app.resolvingSymlinksInPath().path == app.path else { throw Failure.invalidPackage }
        var digests = [String: Data]()
        var size = 0
        func visit(_ url: URL) throws {
            let info = try fm.attributesOfItem(atPath: url.path)
            switch info[.type] as? FileAttributeType {
            case .typeDirectory:
                for item in try fm.contentsOfDirectory(at: url, includingPropertiesForKeys: nil) {
                    try visit(item)
                }
            case .typeRegular:
                let count = (info[.size] as? NSNumber)?.intValue ?? -1
                guard count >= 0, count <= 64*1024*1024 - size else { throw Failure.invalidPackage }
                size += count
                let name = String(url.path.dropFirst(app.path.count))
                digests[name] = Data(SHA256.hash(data: try Data(contentsOf: url, options: .mappedIfSafe)))
            default: throw Failure.invalidPackage
            }
        }
        try visit(app)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return Data(SHA256.hash(data: try encoder.encode(digests)))
    }

    private static func metadata(_ app: URL) throws -> [String: Any] {
        let data = try Data(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
        guard let info = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              info["CFBundleIdentifier"] as? String == "com.duoduocat.cifi",
              info["CFBundleExecutable"] as? String == "CiFi",
              info["CFBundlePackageType"] as? String == "APPL",
              fm.isExecutableFile(atPath: app.appendingPathComponent(executable).path)
        else { throw Failure.invalidPackage }
        return info
    }

    private static func build(_ info: [String: Any]) throws -> Int {
        guard let raw = info["CFBundleVersion"] as? String, let n = Int(raw), n > 0 else { throw Failure.invalidPackage }
        return n
    }

    private static func signature(_ app: URL) throws {
        try command("/usr/bin/codesign", ["--verify", "--strict", "--deep", "--all-architectures", app.path])
    }

    private static func validate(_ app: URL, version: String, after buildNumber: Int) throws -> Data {
        let digest = try seal(app)
        let info = try metadata(app)
        let base = String(version.prefix { $0 != "-" })
        guard !base.isEmpty, info["CiFiReleaseVersion"] as? String == version,
              info["CFBundleShortVersionString"] as? String == base,
              info["CiFiUpdateHealthProtocol"] as? Int == 1,
              try build(info) > buildNumber,
              let raw = info["LSMinimumSystemVersion"] as? String,
              let archs = Bundle(url: app)?.executableArchitectures?.map({ $0.int32Value }),
              archs.contains(CPU_TYPE_ARM64), archs.contains(CPU_TYPE_X86_64)
        else { throw Failure.invalidPackage }
        let numbers = raw.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) ?? -1 }
        guard (1...3).contains(numbers.count), numbers.allSatisfy({ (0...9999).contains($0) }) else { throw Failure.invalidPackage }
        let parts = numbers + [0,0]
        guard ProcessInfo.processInfo.isOperatingSystemAtLeast(
            OperatingSystemVersion(majorVersion: parts[0], minorVersion: parts[1], patchVersion: parts[2])
        ) else { throw Failure.invalidPackage }
        try signature(app)
        return digest
    }

    static func stage(dmg: URL, version: String, target: URL) async throws -> URL {
        let operation = Task.detached(priority: .utility) {
            let parent = target.deletingLastPathComponent()
            guard target.isFileURL, target.lastPathComponent == application,
                  target.resolvingSymlinksInPath().path == target.path,
                  !target.path.hasPrefix("/Volumes/"), !target.path.contains("/AppTranslocation/"),
                  fm.isWritableFile(atPath: parent.path), fm.isWritableFile(atPath: target.path)
            else { throw Failure.location }
            try Task.checkCancellation()
            let id = UUID()
            let work = UpdateHealth.directory(for: id, target: target)
            do {
                try fm.createDirectory(at: work, withIntermediateDirectories: false, attributes: [.posixPermissions:0o700])
            } catch { throw Failure.location }
            let mount = work.appendingPathComponent("image", isDirectory: true)
            var attached = false
            do {
                let oldSeal = try seal(target)
                let current = try build(metadata(target))
                try signature(target)
                try fm.createDirectory(at: mount, withIntermediateDirectories: false)
                try command("/usr/bin/hdiutil", ["attach","-readonly","-nobrowse","-noautoopen","-mountpoint",mount.path,dmg.path])
                attached = true
                try Task.checkCancellation()
                let candidate = mount.appendingPathComponent(application)
                let digest = try validate(candidate, version: version, after: current)
                let staged = work.appendingPathComponent(application)
                try command("/usr/bin/ditto", [candidate.path, staged.path])
                try command("/usr/bin/hdiutil", ["detach", mount.path])
                attached = false
                try fm.removeItem(at: mount)
                guard try validate(staged, version: version, after: current) == digest else { throw Failure.invalidPackage }
                try Task.checkCancellation()
                let plan = Plan(id: id, token: UUID(), ownerPID: getpid(), version: version, oldSeal: oldSeal, newSeal: digest)
                registry.record(plan, at: work)
                return work
            } catch {
                if attached { try? command("/usr/bin/hdiutil", ["detach", mount.path]) }
                // Never descend into a potential mount point during error cleanup.
                if (try? fm.contentsOfDirectory(atPath: mount.path).isEmpty) == true { try? fm.removeItem(at: mount) }
                clean(work)
                throw error is CancellationError ? CancellationError() : Failure.invalidPackage
            }
        }
        return try await withTaskCancellationHandler { try await operation.value } onCancel: { operation.cancel() }
    }

    private static func clean(_ work: URL) {
        guard UpdateHealth.owns(work), !fm.fileExists(atPath: work.appendingPathComponent("image").path) else { return }
        try? fm.removeItem(at: work)
    }

    static func discard(staged work: URL, target: URL) {
        guard registry.take(work, target: target) != nil else { return }
        clean(work)
    }

    /// Pass the validated package identities over a pipe. A helper accepting
    /// filesystem arguments could otherwise be redirected by a caller.
    @MainActor static func launch(staged work: URL, target: URL, background: Bool) throws {
        guard target.path == Bundle.main.bundleURL.path,
              UpdateHealth.processPath(getpid()) == target.appendingPathComponent(executable).path,
              var plan = registry.take(work, target: target) else { throw Failure.launching }
        plan.background = background
        let worker = Process()
        let input = Pipe(), output = Pipe()
        worker.executableURL = target.appendingPathComponent(executable)
        worker.arguments = [UpdateHealth.helperFlag]
        worker.standardInput = input
        worker.standardOutput = output
        worker.standardError = FileHandle.nullDevice
        do {
            // Never rely on an inherited working directory in a bundle being moved.
            worker.currentDirectoryURL = work.deletingLastPathComponent()
            try worker.run()
            try input.fileHandleForWriting.write(contentsOf: JSONEncoder().encode(plan))
            try input.fileHandleForWriting.close()
            var fd = pollfd(fd: output.fileHandleForReading.fileDescriptor, events: Int16(POLLIN), revents: 0)
            guard poll(&fd, 1, 3000) > 0, output.fileHandleForReading.readData(ofLength: 1) == Data([1])
            else { throw Failure.launching }
        } catch {
            if worker.isRunning { worker.terminate() }
            clean(work)
            throw Failure.launching
        }
    }

    static func helperExitCode(arguments: [String]) -> Int32? {
        guard arguments.dropFirst().first == UpdateHealth.helperFlag else { return nil }
        let target = Bundle.main.bundleURL
        let owner = getppid()
        guard arguments.count == 2, target.lastPathComponent == application,
              target.path == target.resolvingSymlinksInPath().path,
              UpdateHealth.processPath(owner) == target.appendingPathComponent(executable).path,
              let data = try? FileHandle.standardInput.readToEnd(), data.count < 2048,
              let plan = try? JSONDecoder().decode(Plan.self, from: data), plan.ownerPID == owner else { return 2 }
        let work = UpdateHealth.directory(for: plan.id, target: target)
        guard UpdateHealth.owns(work) else { return 3 }
        do { try FileHandle.standardOutput.write(contentsOf: Data([1])) } catch { return 4 }
        // Seeing the old process actually exit is mandatory before swapping.
        for _ in 0..<150 where getppid() == owner { usleep(200_000) }
        guard getppid() != owner else { clean(work); return 5 }
        return install(plan, target: target, work: work) ? 0 : 6
    }

    private static func exchange(_ workApp: URL, _ target: URL) throws {
        guard renamex_np(workApp.path, target.path, UInt32(RENAME_SWAP)) == 0 else { throw Failure.location }
    }

    private static func start(_ target: URL, _ plan: Plan, restoring: Bool) throws -> Process {
        let child = Process()
        child.executableURL = target.appendingPathComponent(executable)
        child.arguments = [restoring ? "--update-restored" : "--update-work",
                           plan.id.uuidString, "--update-token", plan.token.uuidString] +
            (plan.background ? [] : ["--show-general"])
        child.standardInput = FileHandle.nullDevice
        child.standardOutput = FileHandle.nullDevice
        child.standardError = FileHandle.nullDevice
        try child.run()
        return child
    }

    private static func healthy(_ child: Process, plan: Plan, work: URL, restoring: Bool) -> Bool {
        let receipt = work.appendingPathComponent(restoring ? "restored" : "ready")
        #if INSTALLER_TESTS
        let attempts = 20
        #else
        let attempts = 150
        #endif
        for _ in 0..<attempts {
            guard child.isRunning else { return false }
            if let proof = UpdateHealth.read(UpdateHealth.Request.self, at: receipt),
               proof.token == plan.token, proof.workerPID == child.processIdentifier,
               proof.version == plan.version {
                // An immediate post-launch crash is still an installation failure.
                if !restoring { usleep(1_000_000) }
                return child.isRunning
            }
            usleep(200_000)
        }
        return false
    }

    private static func install(_ plan: Plan, target: URL, work: URL) -> Bool {
        let staged = work.appendingPathComponent(application)
        let ticket = UpdateHealth.Request(workerPID: getpid(), token: plan.token, version: plan.version)
        var exchanged = false
        var child: Process?
        do {
            guard UpdateHealth.owns(work), try seal(target) == plan.oldSeal else { return false }
            try JSONEncoder().encode(ticket).write(to: work.appendingPathComponent("request.json"), options: .withoutOverwriting)
            guard try seal(staged) == plan.newSeal else { throw Failure.invalidPackage }
            try signature(staged)
            try exchange(staged, target)
            exchanged = true
            guard try seal(target) == plan.newSeal else { throw Failure.invalidPackage }
            let process = try start(target, plan, restoring: false)
            child = process
            guard healthy(process, plan: plan, work: work, restoring: false) else { throw Failure.launching }
            clean(work)
            return true
        } catch {
            // Never signal a PID read from disk or supplied by an app.
            if let child, child.isRunning {
                child.terminate()
                for _ in 0..<25 where child.isRunning { usleep(100_000) }
                if child.isRunning { kill(child.processIdentifier, SIGKILL); child.waitUntilExit() }
            }
            do {
                if exchanged {
                    guard try seal(staged) == plan.oldSeal else { return false }
                    try exchange(staged, target)
                }
                guard try seal(target) == plan.oldSeal else { return false }
                try signature(target)
                let old = try start(target, plan, restoring: true)
                if healthy(old, plan: plan, work: work, restoring: true) { clean(work) }
            } catch {
                // Leave the verified old bundle intact for manual recovery.
                return false
            }
            return false
        }
    }
}
