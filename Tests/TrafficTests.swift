import Foundation

func testTraffic() throws {
    var recorder = TrafficStatistics()
    var sample = DeviceSnapshot()
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    func ingest(_ second: TimeInterval) {
        recorder.ingest(sample, at: start.addingTimeInterval(second))
    }

    sample.received = 1_000
    sample.sent = 100
    sample.uptime = 20
    sample.connectionTime = 10
    sample.route = "test-interface"
    ingest(0)
    precondition(recorder.rates.isEmpty, "First counters establish a baseline")
    sample.received = 1_750
    sample.sent = 350
    sample.down = 600
    sample.up = 100
    ingest(2)
    precondition(recorder.rates.last?.down == 375 && recorder.rates.last?.up == 125)
    ingest(3)
    precondition(recorder.rates.last?.down == 0 && recorder.rates.last?.up == 0, "Unchanged counters indicate real zero")
    sample.down = nil
    sample.up = nil
    sample.sent = 3
    ingest(5)
    precondition(recorder.rates.isEmpty, "Counter rollback must not underflow")
    sample.uptime = 5
    sample.received = 20_000
    ingest(7)
    precondition(recorder.rates.isEmpty, "Reboot with higher counters still breaks the series")
    sample.connectionTime = 2
    ingest(8)
    precondition(recorder.rates.isEmpty, "Reconnecting invalidates prior counters")
    sample.route = "another-interface"
    ingest(9)
    precondition(recorder.rates.isEmpty)
    sample.received = .max
    sample.sent = .max
    ingest(72)
    precondition(recorder.rates.isEmpty, "Long gaps must not produce a false burst")
    ingest(74)
    precondition(recorder.rates.last?.up == 0)
    ingest(74)
    precondition(recorder.rates.isEmpty, "No division by zero")
    ingest(73)
    precondition(recorder.rates.isEmpty)
    recorder.reset()

    sample = DeviceSnapshot()
    sample.down = 12
    ingest(75)
    precondition(recorder.rates.isEmpty, "Missing upload must not display a fabricated zero")
    sample.up = .infinity
    ingest(76)
    precondition(recorder.rates.isEmpty)
    sample.up = -1
    ingest(77)
    precondition(recorder.rates.isEmpty)
    sample.up = 10
    sample.received = 90
    ingest(78)
    precondition(recorder.rates.last?.down == 12 && recorder.rates.last?.up == 10)
    sample.received = 110
    ingest(78.5)
    precondition(recorder.rates.last?.down == 40 && recorder.rates.last?.up == 10)
    sample.online = false
    ingest(79)
    precondition(recorder.rates.isEmpty)

    sample.online = true
    sample.received = nil
    for t in 80...152 { ingest(Double(t)) }
    precondition(recorder.rates.count == 61)
    precondition(recorder.rates.first?.date == start.addingTimeInterval(92))
    recorder.reset()
    precondition(recorder.rates.isEmpty)
}
