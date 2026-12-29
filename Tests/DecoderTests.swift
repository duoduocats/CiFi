import Foundation

func testDecoder() throws {
    func read(_ dashboard: String, stats: String? = nil, modem: String? = nil, board: String? = nil) throws -> DeviceSnapshot {
        try PhotonicatDecoder.decode(dashboard: Data(dashboard.utf8), stats: stats.map { Data($0.utf8) },
                                    modem: modem.map { Data($0.utf8) }, board: board.map { Data($0.utf8) })
    }
    let model = try read(#"""
        {"connection":"mobile","active_egress":"mobile","carrier":"5G","isp_name":"Example",
        "board_temperature":42.5,"wifi_clients_count":3,"dhcp_clients_count":14,
        "charge_percent":86,"on_charging":true,"modem_signal_strength":80,
        "down_speed":4096,"up_speed":1024,"uptime":"运行 2 小时, 6 分钟",
        "local_wan_ip":"10.10.1.2","wan_ip":"203.0.113.7","wan_ipv6":"2001:db8::2",
        "wifi_interfaces":[{"ssid":"Test","key":"synthetic-private"},{"ssid":"Test"},{"ssid":"Upstream","wifi_wan":true}],
        "machine_sn":"synthetic-private","sim_number":"synthetic-private"}
        """#, stats:#"{"today_used":12345,"month_used":3000000000}"#,
        modem:#"""
        {"modem_valid":true,"modem_serving_info":"NR5G-SA  TDD, Cell ID = 42A0, TAC = 4, PCI = 367",
         "modem_serving_quality":"13 dB, -10 dB, -72 dBm, 55 dB",
         "modem_network_info":"TDD NR5G BAND 78","modem_cpin":"synthetic-private"}
        """#,board:#"{"model":"Synthetic","release":{"version":"sample-build"}}"#)
    precondition(model.name == "Synthetic" && model.firmware == "sample-build")
    precondition(model.carrier == "Example" && model.network == "5G" && model.signalBars == 4)
    precondition(model.route == "mobile" && model.online == true && model.uptime == 7560)
    precondition(model.battery == 86 && model.charging == true && model.temperature == 42.5)
    precondition(model.clients == 3 && model.ssid == "Test" && model.wanIPv4 == "10.10.1.2" && model.ipv6 == "2001:db8::2")
    precondition(model.todayBytes == 12345 && model.monthBytes == 3000000000 && model.sessionBytes == nil)
    precondition(model.down == 4096 && model.up == 1024 && model.received == nil && model.sent == nil)
    precondition(model.radios == [RadioInfo(technology:"NR", rsrp:-72, rsrq:-10, sinr:13, band:"n78", pci:"367", cellID:"42A0", mode:"SA")])
    precondition(!String(describing:model).contains("synthetic-private"))

    let lte = try read(#"{"carrier":"4G","uptime":"up 1 minute, 30 seconds","modem_signal_strength":39}"#,
        modem:#"""
        {"modem_serving_info":"LTE FDD LTE B3, Cell ID = ABC, TAC = 123, PCI = 77",
         "modem_serving_quality":"-, -12.5 dB, -108 dBm",
         "cell_carrier_info":"PCC: LTE B3 (PCI=77, ARFCN=1, BW=20) | SCC1: LTE B7 (Active) | SCC2: LTE B5 (Inactive)"}
        """#)
    precondition(lte.signalBars == 1 && lte.uptime == 90)
    precondition(lte.radios == [RadioInfo(technology:"LTE",rsrp:-108,rsrq:-12.5,band:"B3",pci:"77",cellID:"ABC",aggregation:"B3 + B7")])
    let mixed = try read(#"{"carrier":"5G","cell_band":"NR N78","cell_id":"FFC0","battery_soc":77}"#,
        modem:#"{"modem_serving_info":"LTE FDD LTE B20, Cell ID = 42, TAC = 1, PCI = 17"}"#)
    precondition(mixed.battery == 77 && mixed.radios.first?.technology == "LTE")
    precondition(mixed.radios.first?.cellID == "42" && mixed.radios.first?.band == "B20")
    let absent = try read(#"{"carrier":"5G","charge_percent":true,"modem_signal_strength":85,"sim_state":"absent","connection":"none"}"#)
    precondition(absent.online == false && absent.signalBars == nil && absent.battery == nil && absent.network == nil)
    let sparse = try read(#"{"connection":"wired","wifi_signal_percent":100,"down_speed":-1,"charge_percent":255}"#,
                          stats:#"{"today_used":false,"month_used":-1}"#, modem:"not JSON")
    precondition(sparse.signalBars == nil && sparse.network == nil && sparse.radios.isEmpty)
    precondition(sparse.battery == nil && sparse.down == nil && sparse.todayBytes == nil && sparse.monthBytes == nil)
    for bad in ["{}", "not JSON", #"{"status":"error","model":"No"}"#] {
        do { _ = try read(bad); preconditionFailure("Invalid dashboard was accepted") }
        catch PhotonicatDecoder.Failure.invalidDashboard {}
    }
}
