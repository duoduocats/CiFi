import Foundation

@MainActor func testAlerts() {
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    var prefs = Preferences()
    var engine = AlertEngine()
    var device = DeviceSnapshot()
    device.online = true
    device.network = "5G NSA"
    device.battery = 70
    device.temperature = 40
    device.todayBytes = 1_000
    device.radios = [RadioInfo(technology: "NR", rsrp: -90, rsrq: nil, sinr: nil, rssi: nil,
                               band: nil, pci: nil, cellID: nil, mode: nil, aggregation: nil)]
    func poll(_ seconds: Double, _ reachable: Bool = true) -> Set<AlertKind> {
        Set(engine.observe(reachable ? device : nil, reachable: reachable, preferences: prefs,
                           now: start.addingTimeInterval(seconds)))
    }
    precondition(poll(0).isEmpty)
    prefs.enabledAlerts = Set(AlertKind.allCases)
    precondition(poll(1, false).isEmpty && poll(8, false).isEmpty, "No startup outage")
    precondition(poll(10).isEmpty)
    device.battery = 18
    device.radios[0].rsrp = -112
    device.network = "4G"
    device.temperature = 67
    device.todayBytes = 5_000_000_000
    precondition(poll(12).isEmpty && poll(14).isEmpty, "Single or brief samples must not notify")
    device.temperature = nil
    precondition(poll(16) == [.lowBattery, .weakSignal, .downgrade, .traffic])
    device.temperature = 66
    precondition(poll(20).isEmpty && poll(24) == [.hot], "Missing samples interrupt debounce")
    precondition(poll(720).isEmpty, "No repeats for the same episode even after cooldown")

    device.temperature = 64
    device.radios[0].rsrp = -108
    device.battery = 22
    precondition(poll(721).isEmpty && poll(730).isEmpty)
    device.temperature = 68
    device.radios[0].rsrp = -113
    device.battery = 20
    precondition(poll(731).isEmpty && poll(736).isEmpty, "Hysteresis blocks chatter at the threshold")
    device.battery = 100
    precondition(poll(740).isEmpty && poll(744) == [.fullBattery])
    precondition(poll(750, false).isEmpty && poll(751).isEmpty, "A short miss should be silent")
    precondition(poll(755, false).isEmpty && poll(761, false) == [.offline])
    precondition(poll(770).isEmpty && poll(776) == [.recovered])
    precondition(poll(780, false).isEmpty && poll(787, false).isEmpty, "Cooldown for repeated outages")
    precondition(poll(790).isEmpty && poll(800).isEmpty)
    precondition(poll(1500, false).isEmpty && poll(1506, false) == [.offline])

    engine = AlertEngine()
    prefs.enabledAlerts = [.recovered, .fullBattery, .downgrade]
    precondition(poll(1600).isEmpty && poll(1610).isEmpty, "Initial 4G and full battery are not changes")
    device.online = false
    precondition(poll(1620).isEmpty && poll(1626).isEmpty)
    device.online = true
    precondition(poll(1630).isEmpty && poll(1636) == [.recovered], "Recovery can be enabled alone")

    engine = AlertEngine()
    prefs.enabledAlerts = [.lowBattery, .traffic]
    device.battery = 10
    device.charging = true
    device.todayBytes = nil
    precondition(poll(1650).isEmpty && poll(1660).isEmpty, "No unsupported or charging warnings")
    device.charging = false
    device.todayBytes = 4_999_999_999
    precondition(poll(1700).isEmpty && poll(1710) == [.lowBattery])
    device.todayBytes = 5_000_000_000
    precondition(poll(1720).isEmpty && poll(1724) == [.traffic])
    prefs.enabledAlerts = []
    precondition(poll(1800).isEmpty && poll(1808).isEmpty)
}
