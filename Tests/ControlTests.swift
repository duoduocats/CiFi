import Foundation

func testControls() throws {
    // Synthetic form contents only. No request is sent.
    let example: [String: Any] = [
        "modem_valid":true, "modem_model":"RM520N-GL", "modem_tech_pref":"AUTO",
        "modem_roam_pref":"affiliated", "modem_usb_speed":"311", "modem_cpin":"0012",
        "policy_lte_bands":"1:3:7:28", "policy_nr5g_bands":"1:41:77:78",
        "selected_lte_bands":"3:28", "selected_nr5g_bands":"41:78",
        "extra":"not-forwarded"
    ]
    func fixture(_ fields: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: fields)
    }
    func rejects(_ action: DeviceAction, _ data: Data?, _ interfaces: Data? = nil) throws {
        precondition(!ControlPlan.available(modem:data,interfaces:interfaces).contains(action))
        do {
            _ = try ControlPlan.make(action,modem:data,interfaces:interfaces)
            preconditionFailure("Unsafe control was accepted")
        } catch DeviceError.unsupported {}
    }
    let original = try fixture(example)
    precondition(ControlPlan.available(modem:original,interfaces:nil) == [.only4G,.only5G,.restart])
    let request = try ControlPlan.make(.only5G,modem:original,interfaces:nil)
    precondition(request.path == "/api/v2/modem_advanced.json")
    let values = try JSONSerialization.jsonObject(with:request.body) as? [String: String]
    precondition(values == ["modem_tech_pref":"NR5G", "modem_roam_pref":"affiliated", "modem_cpin":"0012",
                            "modem_usb_speed":"311", "desired_lte_bands":"3:28", "desired_nr5g_bands":"41:78"])
    precondition(!String(reflecting:request).contains("0012"))
    precondition(!ControlPlan.confirmed(.only5G,modem:original,interfaces:nil))
    var updated = example
    updated["modem_tech_pref"] = "NR5G"
    let changed = try fixture(updated)
    precondition(ControlPlan.confirmed(.only5G,modem:changed,interfaces:nil))
    precondition(!ControlPlan.confirmed(.only5G,modem:Data(#"{"status":"ok"}"#.utf8),interfaces:nil))
    try rejects(.only5G,changed)
    for key in example.keys where key != "extra" {
        var partial = example
        partial.removeValue(forKey:key)
        try rejects(.only4G,fixture(partial))
    }
    let invalid: [String:Any] = [
        "modem_model":"EM05", "modem_valid":false, "modem_installed":false, "wwan_powered":false,
        "modem_usb_speed":"", "selected_lte_bands":"3::7", "selected_nr5g_bands":"41:79",
        "modem_cpin":"****", "modem_roam_pref":"", "status":"error"
    ]
    for (key,value) in invalid {
        var partial = example
        partial[key] = value
        try rejects(.only4G,fixture(partial))
    }
    updated["modem_model"] = "FM350-GL"
    updated["modem_usb_speed"] = ""
    updated["modem_cpin"] = ""
    let fm = try fixture(updated)
    precondition(ControlPlan.available(modem:fm,interfaces:nil) == [.auto,.only4G,.restart])
    let manual = Data(#"{"network_mode":"manual","sim_enabled":true,"wan_enabled":true,"lan_enabled":true,"onboard_wifi_enabled":true,"pcie_wifi_enabled":false}"#.utf8)
    for action: DeviceAction in [.enableData,.disableData,.prefer5G,.reconnect] {
        try rejects(action,original,manual)
        precondition(!ControlPlan.confirmed(action,modem:original,interfaces:manual))
    }
    let reboot = try ControlPlan.make(.restart,modem:nil,interfaces:nil)
    precondition(reboot.path == "/system/reboot" && reboot.body == Data("{}".utf8))
    precondition(!ControlPlan.confirmed(.restart,modem:original,interfaces:nil))
}
