import Foundation
import Darwin

/// Standalone, never imports CiFi's normal app entry point or reads Keychain.
/// The one disposable executable acts as the original app and both replacements.
@main struct Fixture {
    @MainActor static func main() async throws {
        let args = CommandLine.arguments
        if let result = UpdateInstaller.helperExitCode(arguments: args) { exit(result) }
        let target = Bundle.main.bundleURL
        let parent = target.deletingLastPathComponent()
        let scenario = parent.lastPathComponent
        guard scenario.hasPrefix("sample-"), target.lastPathComponent == "CiFi.app",
              parent.deletingLastPathComponent().lastPathComponent.hasPrefix("cifi-sandbox-")
        else { exit(90) }
        let version = Bundle.main.infoDictionary!["CiFiReleaseVersion"] as! String
        let next = "0.1.0-beta.3"
        let background = scenario.contains("silent")
        func note(_ value: String) {
            try! Data(value.utf8).write(to: parent.appendingPathComponent("outcome"))
        }

        if args.contains("--update-work") {
            precondition(args.contains("--show-general") == !background)
            precondition(version == next)
            if scenario.contains("launch-failure") { exit(12) }
            if scenario.contains("missing") { sleep(10); exit(13) }
            var proposed = args
            if scenario.contains("mismatch") { proposed[4] = UUID().uuidString }
            guard UpdateHealth.acknowledge(arguments: proposed, bundleURL: target, version: version) else {
                exit(14)
            }
            precondition(!UpdateHealth.acknowledge(arguments: args, bundleURL: target, version: version))
            if scenario.contains("crash") { usleep(300_000); exit(15) }
            note("success")
            sleep(2)
            return
        }
        if args.contains("--update-restored") {
            precondition(version == "0.1.0-beta.2")
            precondition(args.contains("--show-general") == !background)
            precondition(UpdateHealth.restoredVersion(arguments: args, bundleURL: target) == next)
            note("restored")
            sleep(1)
            return
        }

        precondition(version == "0.1.0-beta.2")
        let dmg = parent.deletingLastPathComponent().appendingPathComponent("upgrade.dmg")
        let work: URL
        do {
            work = try await UpdateInstaller.stage(dmg: dmg,
                version: scenario.contains("reject-version") ? "0.2.0" : next, target: target)
        } catch {
            if scenario.contains("reject-") { note("rejected"); return }
            throw error
        }
        if scenario.contains("reject-") { fatalError("Invalid candidate was staged") }
        if scenario.contains("discard") {
            UpdateInstaller.discard(staged: work, target: target)
            precondition(!FileManager.default.fileExists(atPath: work.path))
            do { try UpdateInstaller.launch(staged: work, target: target, background: true); exit(91) }
            catch UpdateInstaller.Failure.launching { note("discarded"); return }
        }
        if scenario.contains("tamper") {
            try Data("mutated".utf8).write(to: work.appendingPathComponent("CiFi.app/Contents/Resources/test.txt"))
        }
        try UpdateInstaller.launch(staged: work, target: target, background: background)
        exit(0)
    }
}
