// Offline process-level baseline, isolated from the shipping entry point.
// No device, notifications, service registration, or keychain calls.
import AppKit

@main enum IdleHarness {
    @MainActor static func main() async throws {
        let app=NSApplication.shared
        app.setActivationPolicy(.prohibited)
        var sample=DeviceSnapshot(name:"Fixture",online:true,network:"5G",signalBars:4,battery:66)
        let preview=AppModel(preview:sample)
        let scheduler=DeviceMonitor()
        let interval=DeviceMonitor.interval(preview.preferences,expanded:false,failures:0)
        func draw(){_ = preview.menuImage}
        draw()
        let wall=ProcessInfo.processInfo.systemUptime
        let start=clock()
        for n in 1...2 {
            try await Task.sleep(for:.seconds(interval))
            sample.battery=66-n
            let updated=AppModel(preview:sample)
            _ = updated.menuImage
        }
        scheduler.cancel()
        let elapsed=ProcessInfo.processInfo.systemUptime-wall
        let used=Double(clock()-start)/Double(CLOCKS_PER_SEC)
        var info=rusage()
        getrusage(RUSAGE_SELF,&info)
        print(String(format:"Offline Swift model + renderer, no network or menu window. %.2fs, %.4f%% of a CPU core, peak RSS %.2f MiB",elapsed,used*100/elapsed,Double(info.ru_maxrss)/1048576))
    }
}
