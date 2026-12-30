import Foundation

extension PhotonicatDecoder {
    enum ClientEndpoint: String {
        case lan = "/api/v1/lan_clients.json"
        case wifi = "/api/v1/wifi_clients.json"

        // Only coalesce automatic polls while the panel is open. Older
        // firmware may have its own cache, with an independent expiry.
        var refreshInterval: TimeInterval { self == .lan ? 5 : 10 }
    }

    static func clients(_ data: Data, from endpoint: ClientEndpoint) -> ClientList? {
        guard let json = object(data) else { return nil }
        // The older Wi-Fi API is documented with clients/hostname, while
        // shipped versions also return devices/name.
        let rows = json["devices"] ?? (endpoint == .wifi ? json["clients"] : nil)
        guard let rows = rows as? [Object] else { return nil }
        var records: [String: NetworkClient] = [:]
        var associated = Set<String>()
        for row in rows {
            guard let raw = text(row["mac"]), raw.utf8.count == 17 else { continue }
            let octets = raw.split(separator: ":", omittingEmptySubsequences: false)
            guard octets.count == 6,
                  octets.allSatisfy({ $0.utf8.count == 2 && $0.allSatisfy(\.isHexDigit) })
            else { continue }
            let mac = raw.uppercased()
            let wifi: Bool
            if endpoint == .lan {
                guard let active = bool(row["wifi"]) else { continue }
                wifi = active
            } else {
                wifi = true
            }
            let label = text(row["name"]) ?? text(row["hostname"])
            let previous = records[mac]
            let name = label == "*" ? nil : label
            let ip = text(row["ip"]).flatMap(ipv4)
            records[mac] = NetworkClient(mac: mac, name: name ?? previous?.name, ip: ip ?? previous?.ip)
            if wifi { associated.insert(mac) }
        }
        // A changed or corrupt schema is not an empty network.
        guard rows.isEmpty || !records.isEmpty else { return nil }
        var list = ClientList()
        for client in records.values.sorted(by: { $0.mac < $1.mac }) {
            if associated.contains(client.mac) {
                list.connected.append(client)
            } else {
                list.otherLeases.append(client)
            }
        }
        return list
    }
}
