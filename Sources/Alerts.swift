import Foundation
import UserNotifications

/// Driven exclusively by monitor samples. A missing field cannot confirm a
/// pending threshold, and a persistent condition fires only on its rising edge.
struct AlertEngine {
    private struct Gate {
        var active = false
        var since: Date?

        mutating func change(to value: Bool?, at now: Date, delay: TimeInterval) -> Bool? {
            guard let value, value != active else { since = nil; return nil }
            guard let start = since, start <= now else { since = now; return nil }
            guard now.timeIntervalSince(start) >= delay else { return nil }
            since = nil
            active = value
            return value
        }
    }

    private var gates: [AlertKind: Gate] = [:]
    private var lastSent: [AlertKind: Date] = [:]
    private var hasConnection = false
    private var sawPartialBattery = false
    private var saw5G = false
    private var lastSample: Date?

    mutating func observe(_ snapshot: DeviceSnapshot?, reachable: Bool, preferences p: Preferences, now: Date) -> [AlertKind] {
        guard !p.enabledAlerts.isEmpty else { self = Self(); return [] }
        if let previous = lastSample, now < previous { self = Self() }
        lastSample = now
        let data = reachable ? snapshot : nil
        let online = reachable && data?.online != false
        let battery = data?.battery.flatMap { (0...100).contains($0) ? $0 : nil }
        let power = data?.radios.compactMap(\.rsrp).first(where: \.isFinite)
        let network = data?.network?.uppercased() ?? ""
        let five = network.contains("5G") || network.hasPrefix("NR")
        let four = !five && (network.contains("4G") || network.hasPrefix("LTE"))
        if online { hasConnection = true }
        if let battery, battery < 100 { sawPartialBattery = true }
        if online && five { saw5G = true }

        var alerts: [AlertKind] = []
        for kind in AlertKind.allCases where kind != .recovered {
            // Both directions use the same link state but independent delivery settings.
            guard p.enabledAlerts.contains(kind) || (kind == .offline && p.enabledAlerts.contains(.recovered)) else {
                gates[kind] = nil
                continue
            }
            let active = gates[kind]?.active == true
            let condition: Bool?
            switch kind {
            case .lowBattery:
                condition = battery.map { $0 <= p.lowBattery + (active ? 3 : 0) && data?.charging != true }
            case .fullBattery:
                condition = battery.map { $0 == 100 && sawPartialBattery }
            case .hot:
                condition = data?.temperature.flatMap { $0.isFinite ? $0 >= Double(p.hotTemperature) - (active ? 3 : 0) : nil }
            case .weakSignal:
                condition = online ? power.map { $0 <= Double(p.weakRSRP) + (active ? 4 : 0) } : nil
            case .downgrade:
                condition = online && (five || four) ? (four && saw5G) : nil
            case .offline:
                condition = !online && hasConnection
            case .traffic:
                condition = data?.todayBytes.map { Double($0) >= (p.dailyGB * 1_000_000_000).rounded() }
            case .recovered:
                continue
            }
            let observedAt = kind == .weakSignal ? (data?.radioSampleTime ?? now) : now
            guard let entered = gates[kind, default: Gate()].change(to: condition, at: observedAt, delay: kind == .offline ? 6 : 4),
                  entered || kind == .offline else { continue }
            let event: AlertKind = entered ? kind : .recovered
            guard p.enabledAlerts.contains(event) else { continue }
            let cooldown: TimeInterval = event == .fullBattery ? 3600 : 600
            if let last = lastSent[event], now.timeIntervalSince(last) < cooldown { continue }
            lastSent[event] = now
            alerts.append(event)
        }
        return alerts
    }
}

@MainActor
final class NotificationService: NSObject, UNUserNotificationCenterDelegate {
    private var engine = AlertEngine()
    private var generation = 0
    private var enabled = Set<AlertKind>()

    private var center: UNUserNotificationCenter? {
        // Command-line tests have no bundle identity and should not contact notificationd.
        guard Bundle.main.bundleURL.pathExtension == "app" else { return nil }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        return center
    }

    func status() async -> String {
        guard let center else { return L("请在应用中检查通知权限。", "Check notification access in the app.") }
        switch await center.notificationSettings().authorizationStatus {
        case .authorized, .provisional:
            return L("已允许系统通知", "Notifications allowed")
        case .denied:
            return L("请在系统设置的“通知”中允许 CiFi 发送提醒。", "Allow CiFi notifications in System Settings.")
        default:
            return L("尚未授权", "Not yet authorized")
        }
    }

    func request() async -> String {
        if let center, await center.notificationSettings().authorizationStatus == .notDetermined {
            do { _ = try await center.requestAuthorization(options: [.alert]) }
            catch { return L("暂时无法申请通知权限。", "Couldn't request notification access.") }
        }
        return await status()
    }

    func reset() {
        generation &+= 1
        enabled.removeAll()
        engine = AlertEngine()
    }

    func observe(_ snapshot: DeviceSnapshot?, reachable: Bool, preferences: Preferences, now: Date) {
        enabled = preferences.enabledAlerts
        let events = engine.observe(snapshot, reachable: reachable, preferences: preferences, now: now)
        guard !events.isEmpty, let center else { return }
        let current = generation
        Task { [weak self] in
            let permission = await center.notificationSettings().authorizationStatus
            guard permission == .authorized || permission == .provisional else { return }
            for event in events {
                guard let self, current == self.generation, self.enabled.contains(event) else { continue }
                let content = UNMutableNotificationContent()
                content.title = event.title
                content.body = self.message(event, preferences)
                let request = UNNotificationRequest(identifier: "CiFi." + event.rawValue, content: content, trigger: nil)
                try? await center.add(request)
            }
        }
    }

    private func message(_ kind: AlertKind, _ p: Preferences) -> String {
        switch kind {
        case .lowBattery:
            return L("设备电量已降至 \(p.lowBattery)% 或更低。", "Device battery is at or below \(p.lowBattery)%.")
        case .fullBattery:
            return L("设备电量已达 100%。", "The device battery has reached 100%.")
        case .hot:
            return L("设备温度达到 \(p.hotTemperature)°C。", "Device temperature reached \(p.hotTemperature)°C.")
        case .weakSignal:
            return L("蜂窝信号 RSRP 已降至 \(p.weakRSRP) dBm 或更低。", "Cellular RSRP is at or below \(p.weakRSRP) dBm.")
        case .downgrade:
            return L("设备已从 5G 切换至 4G 网络。", "The device switched from 5G to 4G.")
        case .offline:
            return L("设备或蜂窝网络连接已中断。", "The device or cellular network is disconnected.")
        case .recovered:
            return L("设备网络连接已恢复。", "The device connection is back online.")
        case .traffic:
            let threshold = p.dailyGB.formatted(.number.precision(.fractionLength(0...1)))
            return L("设备今日流量已达到 \(threshold) GB。", "The device has used \(threshold) GB of data today.")
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
        willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }
}
