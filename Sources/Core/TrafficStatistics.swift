import Foundation

/// In-memory samples only. Session, daily and monthly totals belong to the
/// device and are never inferred from how long CiFi has been running.
struct TrafficStatistics {
    static let historySeconds: TimeInterval = 60
    // With a maximum 10 s open-panel interval, a slower pair can still be
    // measured, but should not be connected across an inactive period.
    static let maximumLineGap: TimeInterval = 15

    private(set) var rates: [SpeedSample] = []
    private var previous: (time: Date, device: DeviceSnapshot)?

    mutating func reset() {
        previous = nil
        rates.removeAll(keepingCapacity: true)
    }

    mutating func ingest(_ snapshot: DeviceSnapshot, at date: Date) {
        guard date.timeIntervalSinceReferenceDate.isFinite, snapshot.online != false else {
            reset()
            return
        }
        var down = Self.validRate(snapshot.down)
        var up = Self.validRate(snapshot.up)
        if let old = previous {
            let elapsed = date.timeIntervalSince(old.time)
            let source = old.device
            let changed = snapshot.route != source.route ||
                Self.changed(snapshot.ssid, source.ssid) || Self.changed(snapshot.wanIPv4, source.wanIPv4)
            let rolledBack = Self.fell(snapshot.uptime, source.uptime) ||
                Self.fell(snapshot.connectionTime, source.connectionTime) ||
                Self.fell(snapshot.received, source.received) || Self.fell(snapshot.sent, source.sent)
            if elapsed <= 0 || elapsed > Self.historySeconds || changed || rolledBack {
                reset()
            } else {
                if let current = snapshot.received, let last = source.received {
                    down = Self.validRate(Double(current - last) / elapsed) ?? down
                }
                if let current = snapshot.sent, let last = source.sent {
                    up = Self.validRate(Double(current - last) / elapsed) ?? up
                }
            }
        }
        previous = (date, snapshot)
        // Never show stale speeds or synthesize a missing measurement as zero.
        guard let down, let up else {
            rates.removeAll(keepingCapacity: true)
            return
        }
        let oldest = date.addingTimeInterval(-Self.historySeconds)
        rates.removeAll { $0.date < oldest }
        rates.append(SpeedSample(date: date, down: down, up: up))
    }

    private static func validRate(_ value: Double?) -> Double? {
        guard let value, value.isFinite, value >= 0 else { return nil }
        return value
    }

    private static func changed(_ current: String?, _ previous: String?) -> Bool {
        guard let current, let previous else { return false }
        return current != previous
    }

    private static func fell<T: Comparable>(_ current: T?, _ previous: T?) -> Bool {
        guard let current, let previous else { return false }
        return current < previous
    }
}
