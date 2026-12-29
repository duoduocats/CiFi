import Foundation
import Network

/// pcat-manager-web, dashboard_json / data_stats_api / api_model_basic.
/// Ignore unknown fields. Responses may also contain SIM identifiers and passwords.
enum PhotonicatDecoder {
    enum Failure: Error { case invalidDashboard }
    private typealias Object = [String: Any]

    static func decode(dashboard: Data, stats: Data?, modem: Data?, board: Data?) throws -> DeviceSnapshot {
        guard let data = object(dashboard),
              ["charge_percent", "battery_soc", "modem_signal_strength", "connection", "board_temperature",
               "modem_mode", "cell_tech", "openwrt_version", "model", "wifi_clients_count"]
                .contains(where: { data[$0] != nil }) else { throw Failure.invalidDashboard }

        let system = object(board)
        let release = system?["release"] as? Object
        var result = DeviceSnapshot()
        result.name = text(data["model"]) ?? text(system?["model"])
        result.firmware = text(data["openwrt_version"]) ?? text(release?["version"])
            ?? text(data["firmware_version"]).map { "MCU " + $0 }
        result.uptime = uptime(data["uptime"])
        result.route = text(data["connection"]) ?? text(data["network_route_mode"])
        // The current default route can differ from the configured or preferred WAN.
        if let egress = data["active_egress"] as? String {
            if ["wan", "lan", "wifi", "mobile"].contains(egress) { result.online = true }
            if egress.isEmpty { result.online = false }
        } else if let route = result.route {
            if ["mobile", "wired"].contains(route) { result.online = true }
            if route == "none" { result.online = false }
        }

        result.battery = integer(data["charge_percent"], in: 0...100) ?? integer(data["battery_soc"], in: 0...100)
        result.charging = bool(data["on_charging"])
        if let temp = number(data["board_temperature"]), (-60...150).contains(temp) {
            result.temperature = temp
        }
        result.clients = integer(data["wifi_clients_count"], in: 0...65535)
        result.wanIPv4 = text(data["local_wan_ip"]).flatMap(ipv4) ?? text(data["wan_ip"]).flatMap(ipv4)
        result.ipv6 = text(data["wan_ipv6"]).flatMap { IPv6Address($0) == nil ? nil : $0 }
        if let interfaces = data["wifi_interfaces"] as? [Object] {
            let apNames = interfaces.filter { bool($0["wifi_wan"]) != true && bool($0["disabled"]) != true }
                .compactMap { text($0["ssid"]) }
            var seen = Set<String>()
            let names = apNames.filter { seen.insert($0).inserted }
            if !names.isEmpty { result.ssid = names.joined(separator: " · ") }
        }

        // These are *already* router-side byte deltas per second across the LAN.
        // Never difference a speed again or integrate it as cellular lifetime usage.
        result.down = number(data["down_speed"]).flatMap { $0 >= 0 ? $0 : nil }
        result.up = number(data["up_speed"]).flatMap { $0 >= 0 ? $0 : nil }
        if let totals = object(stats) { // /api/v1/data_stats.json?network_type=mobile
            result.todayBytes = counter(totals["today_used"])
            result.monthBytes = counter(totals["month_used"])
        }

        let details = object(modem)
        guard bool(data["wwan_powered"]) != false, bool(data["modem_installed"]) != false,
              text(data["sim_state"]) != "absent", bool(details?["wwan_powered"]) != false else {
            return result
        }
        if let strength = number(data["modem_signal_strength"]), (0...100).contains(strength) {
            // Same thresholds as mobile_signal_strength_img in templates/_base.html.
            result.signalBars = min(4, Int(strength / 20))
        }
        result.carrier = text(data["isp_name"]) ?? text(data["enhanced_isp_full"])
        result.network = ["carrier", "cell_tech", "modem_mode"].lazy
            .compactMap { generation(text(data[$0])) }.first
        let valid = bool(details?["modem_valid"]) != false ? details : nil
        result.radios = radios(dashboard: data, modem: valid, generation: result.network)
        if result.network == nil, let technology = result.radios.first?.technology {
            result.network = generation(technology)
        }
        return result
    }

    private static func object(_ data: Data?) -> Object? {
        guard let data, data.count <= 1_048_576,
              let json = try? JSONSerialization.jsonObject(with: data) as? Object,
              json["error"] == nil, !["error","failed"].contains(json["status"] as? String ?? "") else { return nil }
        return json
    }

    private static func text(_ value: Any?) -> String? {
        guard let raw = value as? String, raw.utf8.count <= 512,
              !raw.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { return nil }
        let value = raw.trimmingCharacters(in: .whitespaces)
        return ["", "-", "--", "n/a", "null", "unknown"].contains(value.lowercased()) ? nil : value
    }

    private static func number(_ value: Any?) -> Double? {
        guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue.isFinite else { return nil }
        return n.doubleValue
    }
    private static func integer(_ value: Any?, in range: ClosedRange<Int>) -> Int? {
        guard let n = number(value), let i = Int(exactly: n), range.contains(i) else { return nil }
        return i
    }
    private static func counter(_ value: Any?) -> UInt64? {
        guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }
        return UInt64(n.stringValue)
    }
    private static func bool(_ value: Any?) -> Bool? {
        guard let n = value as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() else { return nil }
        return n.boolValue
    }
    private static func ipv4(_ s: String) -> String? { IPv4Address(s) == nil ? nil : s }

    // The dashboard supplies localized, rounded text, not a boot timestamp.
    private static func uptime(_ value: Any?) -> TimeInterval? {
        if let seconds = number(value), seconds >= 0 { return seconds }
        guard let s = text(value) else { return nil }
        let units = ["day":86400, "hour":3600, "minute":60, "second":1, "天":86400, "小时":3600, "分钟":60, "秒":1]
        var seconds = 0
        let fields = s.split(whereSeparator: { $0 == "," || $0 == "，" })
        guard fields.count == 2 else { return nil }
        for field in fields {
            let parts = field.split(separator: " ")
            guard parts.count >= 2, let n = Int(parts[parts.count - 2]), (0...1_000_000).contains(n),
                  let suffix = parts.last, let unit = units[String(suffix.hasSuffix("s") ? suffix.dropLast() : suffix)] else { return nil }
            seconds += n * unit
        }
        return Double(seconds)
    }

    private static func generation(_ value: String?) -> String? {
        guard let value else { return nil }
        let tokens = Set(value.uppercased().split { !$0.isLetter && !$0.isNumber })
        if !tokens.isDisjoint(with: ["NR5G", "NR", "5G"]) { return "5G" }
        if !tokens.isDisjoint(with: ["LTE", "4G"]) { return "4G" }
        if !tokens.isDisjoint(with: ["WCDMA", "3G", "HSPA"]) { return "3G" }
        if !tokens.isDisjoint(with: ["GSM", "2G"]) { return "2G" }
        return nil
    }

    private static func capture(_ pattern: String, _ value: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let hit = regex.firstMatch(in: value, range: NSRange(value.startIndex..., in:value)),
              let range = Range(hit.range(at: 1), in: value) else { return nil }
        return String(value[range])
    }

    private static func band(_ value: String) -> String? {
        if let nr = capture(#"\b(?:NR5G\s+BAND\s*|N)(\d{1,3})\b"#, value) { return "n" + nr }
        if let lte = capture(#"\b(?:LTE\s+BAND\s*|B)(\d{1,3})\b"#, value) { return "B" + lte }
        return nil
    }

    // The firmware publishes only one serving-cell quality tuple. CA components
    // may add bands, but cannot provide a second radio's signal measurements.
    private static func radios(dashboard d: Object, modem m: Object?, generation current: String?) -> [RadioInfo] {
        let serving = text(m?["modem_serving_info"]) ?? ""
        let network = text(m?["modem_network_info"]) ?? ""
        guard let tech = generation(serving) ?? generation(network) ?? current,
              ["5G","4G"].contains(tech) else { return [] }
        var radio = RadioInfo(technology: tech == "5G" ? "NR" : "LTE")
        if tech == "5G" {
            radio.mode = capture(#"\b(NSA|SA)\b"#, serving+" "+network)?.uppercased()
        }
        let id = text(m?["modem_cell_id"]) ?? (tech == current ? text(d["cell_id"]) : nil)
        radio.cellID = capture(#"\bCell ID\s*=\s*([A-F0-9]{1,16})\b"#,serving)
            ?? id.flatMap { capture(#"^([A-F0-9]{1,16})$"#, $0) }
        radio.pci = capture(#"\bPCI\s*=\s*(\d{1,4})\b"#,serving)
        let reportedBands = [serving, network, text(d["cell_band"]) ?? ""]
        radio.band = reportedBands.lazy.compactMap(band).first { $0.hasPrefix(tech == "5G" ? "n" : "B") }
        if let quality = text(m?["modem_serving_quality"]) ?? text(m?["modem_cell_signal_details"]) {
            let values = quality.split(separator:",", omittingEmptySubsequences:false)
            if values.count == 3 || values.count == 4 {
                func metric(_ i: Int, unit: String, range: ClosedRange<Double>) -> Double? {
                    let parts = values[i].split(separator:" ")
                    guard parts.count == 2, parts[1] == unit, let n = Double(parts[0]), range.contains(n) else { return nil }
                    return n
                }
                radio.sinr = metric(0,unit:"dB",range:-60...90)
                radio.rsrq = metric(1,unit:"dB",range:-60...20)
                radio.rsrp = metric(2,unit:"dBm",range:-180 ... -1)
                // The optional fourth number is SRXLEV, not RSSI.
            }
        }
        if let info = text(m?["cell_carrier_info"]) {
            let components = info.split(separator:"|").map(String.init)
            let active = components.filter { $0.contains("PCC:") || ($0.contains("SCC") && $0.contains("(Active)")) }
            let bands = active.compactMap { band($0) }
            if bands.count > 1 { radio.aggregation = bands.joined(separator:" + ") }
        }
        let anyValue = radio.rsrp != nil || radio.rsrq != nil || radio.sinr != nil ||
            radio.band != nil || radio.cellID != nil || radio.pci != nil || radio.mode != nil || radio.aggregation != nil
        return anyValue ? [radio] : []
    }
}
