import Foundation
import AppKit
import Network

final class NetworkMonitor {
    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label:"com.duoduocat.cifi.network", qos:.utility)
    private var observers: [NSObjectProtocol] = []
    private var hasPath = false
    func start(change:@escaping @MainActor () -> Void, sleep:@escaping @MainActor () -> Void, wake:@escaping @MainActor () -> Void) {
        monitor.pathUpdateHandler = { [weak self] _ in
            guard let self else { return }
            if hasPath { Task { @MainActor in change() } }
            hasPath = true
        }
        monitor.start(queue:queue)
        let center=NSWorkspace.shared.notificationCenter
        observers.append(center.addObserver(forName:NSWorkspace.willSleepNotification,object:nil,queue:.main){ _ in
            MainActor.assumeIsolated { sleep() }
        })
        observers.append(center.addObserver(forName:NSWorkspace.didWakeNotification,object:nil,queue:.main){ _ in
            MainActor.assumeIsolated { wake() }
        })
    }
    deinit {
        monitor.cancel()
        for token in observers { NSWorkspace.shared.notificationCenter.removeObserver(token) }
    }
}

@MainActor final class DeviceMonitor {
    private var timer: Task<Void,Never>?
    private(set) var failures=0
    var expanded=false
    func cancel(){ timer?.cancel();timer=nil }
    func reset(){cancel();failures=0}
    func failed(){failures=min(failures+1,7)}
    static func interval(_ p:Preferences, expanded:Bool, failures:Int)->Double {
        if failures>0 {return min(300,5*pow(2,Double(min(failures-1,6))))}
        return expanded ? min(10,max(1,p.openInterval)) : min(300,max(10,p.closedInterval))
    }
    func schedule(_ interval:Double, _ fire:@escaping @MainActor () -> Void){
        cancel()
        timer=Task {
            do {try await Task.sleep(for:.seconds(interval),tolerance:.milliseconds(interval>=10 ? 750 : 75))}
            catch {return}
            if !Task.isCancelled {fire()}
        }
    }
}
