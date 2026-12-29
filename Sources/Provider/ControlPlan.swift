import Foundation

/// Builds only the normal management UI's requests. Keep this value scoped to the
/// confirmed request: the advanced modem form may contain a SIM PIN.
struct ControlPlan: Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    let path: String
    let body: Data
    var description: String { "ControlPlan(body redacted)" }
    var debugDescription: String { description }

    private init(path: String, body: Data) {
        self.path = path
        self.body = body
    }

    private static func preference(_ action: DeviceAction) -> String? {
        switch action {
        case .auto: return "AUTO"
        case .only4G: return "LTE"
        case .only5G: return "NR5G"
        // app.py config_network_toggle ignores the 'sim' flag and recomputes
        // several interfaces from network_mode. Neither manual nor custom is a
        // supported independent data toggle. WWAN power would also disable SMS.
        case .enableData, .disableData, .prefer5G, .reconnect, .restart: return nil
        }
    }

    static func available(modem: Data?, interfaces: Data?) -> [DeviceAction] {
        guard let config = configuration(modem) else { return [.restart] }
        let choices: [DeviceAction] = [.auto, .only4G, .only5G]
        return choices.filter { preference($0) != config.modem_tech_pref } + [.restart]
    }

    static func make(_ action: DeviceAction, modem: Data?, interfaces: Data?) throws -> ControlPlan {
        if action == .restart {
            return ControlPlan(path: "/system/reboot", body: Data("{}".utf8))
        }
        guard let requested = preference(action), let config = configuration(modem),
              requested != config.modem_tech_pref else { throw DeviceError.unsupported }

        // The server reapplies ALL six inputs. Never substitute a default,
        // silently drop a band, or replay unrelated fields from basic.json.
        let payload = [
            "modem_tech_pref": requested,
            "modem_cpin": config.modem_cpin,
            "modem_roam_pref": config.modem_roam_pref,
            "modem_usb_speed": config.modem_usb_speed,
            "desired_lte_bands": config.selected_lte_bands,
            "desired_nr5g_bands": config.selected_nr5g_bands
        ]
        let data = try JSONSerialization.data(withJSONObject: payload)
        return ControlPlan(path: "/api/v2/modem_advanced.json", body: data)
    }

    /// The advanced POST acknowledges queued work. Only a new authenticated
    /// basic.json reading can confirm the saved preference. It does not prove
    /// a cellular attachment or a successful reboot.
    static func confirmed(_ action: DeviceAction, modem: Data?, interfaces: Data?) -> Bool {
        guard let expected = preference(action), let config = configuration(modem) else { return false }
        return config.modem_tech_pref == expected
    }

    // Only fields used by templates/modem.html request_set_modem_config,
    // plus capability/readiness checks. Decode strictly to fail closed.
    private struct Modem: Decodable {
        let modem_valid: Bool
        let modem_model, modem_tech_pref, modem_roam_pref, modem_usb_speed, modem_cpin: String
        let policy_lte_bands, policy_nr5g_bands, selected_lte_bands, selected_nr5g_bands: String
        let modem_installed, wwan_powered: Bool?
        let status: String?
    }

    private static func configuration(_ data: Data?) -> Modem? {
        guard let data, data.count <= 1_048_576,
              let m = try? JSONDecoder().decode(Modem.self, from: data),
              m.status == nil || m.status == "ok", m.modem_valid, m.modem_installed != false,
              m.wwan_powered != false, ["AUTO","LTE","NR5G"].contains(m.modem_tech_pref),
              ["any","affiliated","no"].contains(m.modem_roam_pref),
              m.modem_cpin.isEmpty || ((3...4).contains(m.modem_cpin.utf8.count) &&
                                       m.modem_cpin.utf8.allSatisfy({ (48...57).contains($0) })),
              validBands(m.selected_lte_bands, policy: m.policy_lte_bands),
              validBands(m.selected_nr5g_bands, policy: m.policy_nr5g_bands) else { return nil }

        let model = m.modem_model.uppercased()
        guard model.utf8.count <= 128, !model.contains("EM05"),
              model.range(of: #"\b(?:R[MG](?:520|500[UQ])|FM350)"#, options: .regularExpression) != nil else { return nil }
        // FM350 and 500U don't expose the QCFG USB selector. These models
        // may legitimately return an explicitly empty USB setting.
        let fm350 = model.contains("FM350")
        if fm350 && m.modem_roam_pref == "no" { return nil }
        if m.modem_usb_speed.isEmpty {
            guard fm350 || model.contains("500U") else { return nil }
        } else if !["20","311","312"].contains(m.modem_usb_speed) { return nil }
        return m
    }

    private static func validBands(_ selected: String, policy: String) -> Bool {
        func bands(_ text: String) -> Set<Int>? {
            guard !text.isEmpty, text.utf8.count <= 1024 else { return nil }
            var numbers = Set<Int>()
            for item in text.split(separator: ":", omittingEmptySubsequences: false) {
                guard let n = Int(item), (1...999).contains(n), String(n) == item,
                      numbers.insert(n).inserted else { return nil }
            }
            return numbers
        }
        guard let allowed = bands(policy), let current = bands(selected) else { return false }
        return current.isSubset(of: allowed)
    }
}
