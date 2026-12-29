import Foundation
import Darwin

/// Only a child of the updater can acknowledge an installation. No device
/// connection, account or network access is involved in this check.
enum UpdateHealth {
    private static let worker = "--cifi-install-worker"
    static var helperFlag: String { worker }

    struct Request: Codable {
        let workerPID: Int32
        let token: UUID
        let version: String
    }

    static func processPath(_ pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(4 * MAXPATHLEN))
        guard pid > 1, proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return String(cString: buffer)
    }

    static func directory(for id: UUID, target: URL) -> URL {
        target.deletingLastPathComponent().appendingPathComponent(".cifi-\(id.uuidString).noindex", isDirectory: true)
    }

    static func owns(_ directory: URL) -> Bool {
        guard let info = try? FileManager.default.attributesOfItem(atPath: directory.path) else { return false }
        return info[.type] as? FileAttributeType == .typeDirectory &&
            (info[.ownerAccountID] as? NSNumber)?.uint32Value == getuid() &&
            (info[.posixPermissions] as? NSNumber)?.intValue == 0o700
    }

    static func read<T: Decodable>(_ type: T.Type, at url: URL) -> T? {
        guard let info = try? FileManager.default.attributesOfItem(atPath: url.path),
              info[.type] as? FileAttributeType == .typeRegular,
              (info[.ownerAccountID] as? NSNumber)?.uint32Value == getuid(),
              let length = (info[.size] as? NSNumber)?.intValue, (1...2048).contains(length),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private static func respond(_ flag: String, _ args: [String], _ bundle: URL, version: String?) -> String? {
        let target = bundle.resolvingSymlinksInPath()
        guard target.lastPathComponent == "CiFi.app",
              let index = args.firstIndex(of: flag), args.count >= index + 4,
              let id = UUID(uuidString: args[index + 1]), args[index + 2] == "--update-token",
              let token = UUID(uuidString: args[index + 3]) else { return nil }
        let work = directory(for: id, target: target)
        let helperPaths = [target, work.appendingPathComponent("CiFi.app")].map {
            $0.appendingPathComponent("Contents/MacOS/CiFi").path
        }
        guard owns(work), let parent = processPath(getppid()), helperPaths.contains(parent),
              let request = read(Request.self, at: work.appendingPathComponent("request.json")),
              request.workerPID == getppid(), request.token == token,
              version == nil || version == request.version else { return nil }
        let receipt = work.appendingPathComponent(flag == "--update-work" ? "ready" : "restored")
        do {
            let proof = Request(workerPID: getpid(), token: token, version: request.version)
            try JSONEncoder().encode(proof).write(to: receipt, options: .withoutOverwriting)
            return request.version
        } catch { return nil }
    }

    static func restoredVersion(arguments: [String], bundleURL: URL) -> String? {
        respond("--update-restored", arguments, bundleURL, version: nil)
    }

    @discardableResult
    static func acknowledge(arguments: [String], bundleURL: URL, version: String) -> Bool {
        respond("--update-work", arguments, bundleURL, version: version) != nil
    }
}
