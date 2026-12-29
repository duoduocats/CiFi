import Foundation

/// A DHCP lease can survive disconnection. Only stations reported by the
/// access point belong in the online count. Never persist client identities.
struct NetworkClient: Equatable, Identifiable, Sendable {
    let mac: String
    let name: String?
    let ip: String?
    var id: String { mac }
}

struct ClientList: Equatable, Sendable {
    var connected: [NetworkClient] = []
    var otherLeases: [NetworkClient] = []
}

enum ClientReport: Equatable, Sendable {
    case notRequested, unavailable
    case available(ClientList)
}
