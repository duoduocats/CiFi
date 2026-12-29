import Foundation

func testClientList() throws {
    func decode(_ json: String, _ endpoint: PhotonicatDecoder.ClientEndpoint = .lan) -> ClientList? {
        PhotonicatDecoder.clients(Data(json.utf8), from: endpoint)
    }
    let active = NetworkClient(mac: "02:00:00:00:00:AA", name: "Mobile", ip: "192.0.2.11")
    let other = NetworkClient(mac: "02:00:00:00:00:BB", name: nil, ip: "192.0.2.12")
    let unnamed = NetworkClient(mac: "02:00:00:00:00:CC", name: nil, ip: nil)
    let mixed = decode(#"""
    {"dhcp_count":10,"wifi_count":2,"devices":[
        {"mac":"02:00:00:00:00:aa","name":"Mobile","ip":"192.0.2.11","wifi":true},
        {"mac":"02:00:00:00:00:AA","wifi":false},
        {"mac":"02:00:00:00:00:bb","ip":"192.0.2.12","name":"*","wifi":false},
        {"mac":"02:00:00:00:00:cc","name":"","ip":"","wifi":true},
        {"mac":"02:00:00:00:00:dd","ip":"192.0.2.23"},
        {"mac":"invalid","wifi":true}
    ]}
    """#)
    precondition(mixed == ClientList(connected:[active, unnamed], otherLeases:[other]))
    var device = DeviceSnapshot(clients: 7)
    device.clientReport = .available(mixed!)
    precondition(device.connectedCount == 2)
    device.clientReport = .unavailable
    precondition(device.connectedCount == 7)
    let noStations = decode(#"{"devices":[{"mac":"02:00:00:00:00:bb","ip":"192.0.2.12","wifi":false}]}"#)
    precondition(noStations == ClientList(connected: [], otherLeases: [other]))
    device.clientReport = .available(noStations!)
    precondition(device.connectedCount == 0)
    precondition(decode(#"{"devices":[]}"#) == ClientList())
    let legacy = #"{"devices":[{"mac":"02:00:00:00:00:aa","ip":"192.0.2.11","name":"Mobile"}]}"#
    precondition(decode(legacy) == nil)
    precondition(decode(legacy,.wifi) == ClientList(connected:[active]))
    let documented = #"{"clients":[{"mac":"02:00:00:00:00:aa","ip":"192.0.2.11","hostname":"Mobile"}]}"#
    precondition(decode(documented,.wifi) == ClientList(connected:[active]))
    let invalid = #"{"devices":[{"mac":"02:00:00:00:00:cc","ip":"bad","name":"bad\nname","wifi":true}]}"#
    precondition(decode(invalid) == ClientList(connected:[unnamed]))
    for bad in ["{}", "invalid", #"{"status":"error","devices":[]}"#, #"{"devices":[{}]}"#] {
        precondition(decode(bad) == nil && decode(bad,.wifi) == nil)
    }
}
