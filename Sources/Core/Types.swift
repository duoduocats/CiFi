import SwiftUI

enum Language {
    static let chinese = Locale.preferredLanguages.first?.hasPrefix("zh") == true
}
func L(_ zh:String, _ en:String) -> String { Language.chinese ? zh : en }

struct RadioInfo: Equatable, Sendable {
    var technology: String
    var rsrp, rsrq, sinr, rssi: Double?
    var band, pci, cellID, mode, aggregation: String?
}
struct DeviceSnapshot: Equatable, Sendable {
    var name: String?
    var online: Bool?
    var carrier, network: String?
    var signalBars, battery: Int?
    var charging: Bool?
    var temperature: Double?
    var clients: Int?
    var clientReport: ClientReport = .notRequested
    var connectedCount: Int? {
        // The dashboard count is cached longer than the station list.
        if case .available(let list) = clientReport { return list.connected.count }
        return clients
    }
    var sessionBytes, todayBytes, monthBytes: UInt64?
    var radios: [RadioInfo] = []
    var wanIPv4, ipv6, dns, ssid, firmware: String?
    var uptime, connectionTime: TimeInterval?
    var received, sent: UInt64?
    var down, up: Double?
    var route: String?
    var radioSampleTime: Date?
}
struct SpeedSample: Equatable, Sendable {
    var date: Date
    var down, up: Double
}
enum DeviceAction: String, CaseIterable, Sendable {
    case auto, prefer5G, only4G, only5G, enableData, disableData, reconnect, restart
    var title: String {
        switch self {
        case .auto: return L("自动选择","Automatic")
        case .prefer5G: return L("5G 优先","Prefer 5G")
        case .only4G: return L("仅 4G","4G only")
        case .only5G: return L("仅 5G","5G only")
        case .enableData: return L("开启移动数据","Enable mobile data")
        case .disableData: return L("关闭移动数据","Disable mobile data")
        case .reconnect: return L("重新连接","Reconnect")
        case .restart: return L("重启设备","Restart device")
        }
    }
}
struct DeviceCapabilities: Equatable, Sendable {
    var actions: [DeviceAction] = []
}

enum TrafficUnit: String, Codable, CaseIterable {
    case decimal, binary, bits
    var title: String {
        switch self {
        case .decimal: return "MB/s · GB"
        case .binary: return "MiB/s · GiB"
        case .bits: return "Mbps · GB"
        }
    }
    func format(_ bytes: Double, rate: Bool = false) -> String {
        guard bytes.isFinite, bytes >= 0 else { return "—" }
        let bitRate = rate && self == .bits
        let base = self == .binary ? 1024.0 : 1000.0
        let tokens = bitRate ? ["bps","Kbps","Mbps","Gbps","Tbps","Pbps"] :
            (self == .binary ? ["B","KiB","MiB","GiB","TiB","PiB"] : ["B","KB","MB","GB","TB","PB"])
        var n = bitRate ? bytes * 8 : bytes, index = 0
        while n >= base && index < tokens.count-1 { index += 1; n /= base }
        let value = String(format: n < 10 && index > 0 ? "%.1f" : "%.0f", n)
        return value + " " + tokens[index] + (rate && !bitRate ? "/s" : "")
    }
}

enum SettingsSection: String, CaseIterable {
    case general, menu, device, refresh, notifications, about
    var title: String {
        switch self {
        case .general: return L("通用","General")
        case .menu: return L("菜单栏","Menu Bar")
        case .device: return L("设备管理","Device")
        case .refresh: return L("刷新频率","Refresh")
        case .notifications: return L("通知","Notifications")
        case .about: return L("关于","About")
        }
    }
    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .menu: return "menubar.rectangle"
        case .device: return "wifi.router"
        case .refresh: return "arrow.triangle.2.circlepath"
        case .notifications: return "bell"
        case .about: return "info.circle"
        }
    }
}
enum MenuField: String, CaseIterable, Codable {
    case signal, network, battery, upload, download, temperature, today
    var title: String {
        switch self {
        case .signal: return L("蜂窝信号","Cellular signal")
        case .network: return L("网络制式","Network type")
        case .battery: return L("设备电量","Device battery")
        case .upload: return L("上传速度","Upload speed")
        case .download: return L("下载速度","Download speed")
        case .temperature: return L("设备温度","Temperature")
        case .today: return L("今日流量","Data today")
        }
    }
    var symbol: String {
        switch self {
        case .signal: return "cellularbars"
        case .network: return "antenna.radiowaves.left.and.right"
        case .battery: return "battery.75"
        case .upload: return "arrow.up"
        case .download: return "arrow.down"
        case .temperature: return "thermometer.medium"
        case .today: return "chart.bar"
        }
    }
}
enum AlertKind: String, CaseIterable, Codable {
    case lowBattery, fullBattery, hot, weakSignal, downgrade, offline, recovered, traffic
    var title: String {
        switch self {
        case .lowBattery: return L("电量过低","Low battery")
        case .fullBattery: return L("充电完成","Fully charged")
        case .hot: return L("设备过热","High temperature")
        case .weakSignal: return L("信号过弱","Weak signal")
        case .downgrade: return L("5G 降至 4G","5G to 4G")
        case .offline: return L("连接断开","Connection lost")
        case .recovered: return L("连接恢复","Reconnected")
        case .traffic: return L("今日流量达到阈值","Daily data limit")
        }
    }
    var symbol: String {
        switch self {
        case .lowBattery: return "battery.25"
        case .fullBattery: return "battery.100"
        case .hot: return "thermometer.high"
        case .weakSignal: return "cellularbars"
        case .downgrade: return "arrow.down.right"
        case .offline: return "wifi.slash"
        case .recovered: return "wifi"
        case .traffic: return "chart.bar"
        }
    }
}

struct Preferences: Codable, Equatable {
    var compact = false
    var fields: [MenuField] = [.signal,.network,.battery]
    var unit: TrafficUnit = .decimal
    var rememberPassword = false
    var autoLogin = false
    var manualAddress = ""
    var openInterval: Double = 2
    var closedInterval: Double = 30
    var enabledAlerts: Set<AlertKind> = []
    var lowBattery = 20
    var hotTemperature = 65
    var weakRSRP = -110
    var dailyGB = 5.0
}
struct SettingsStore {
    private let defaults = UserDefaults.standard
    func load() -> Preferences {
        guard let d = defaults.data(forKey:"preferences"),
              var p = try? JSONDecoder().decode(Preferences.self,from:d) else { return Preferences() }
        p.openInterval = min(10,max(1,p.openInterval))
        p.closedInterval = min(300,max(10,p.closedInterval))
        return p
    }
    func save(_ preferences: Preferences) {
        if let data = try? JSONEncoder().encode(preferences) { defaults.set(data,forKey:"preferences") }
    }
}
