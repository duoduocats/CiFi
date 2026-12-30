import Foundation
import Network
import SystemConfiguration

enum DeviceError: Error, Equatable, LocalizedError {
    case address, unknownDevice, unreachable, pin, credentials, loginLimited, expired, malformed, unsupported, busy, rejected, keychain
    var errorDescription: String? {
        switch self {
        case .address: return L("请输入有效的局域网 IP 地址和端口。","Enter a private IPv4 address and valid port.")
        case .unknownDevice: return L("未识别到光影猫二代。","Photonicat 2 was not detected.")
        case .unreachable: return L("无法连接设备，请检查网络和管理地址。","Device unreachable. Check your network and management address.")
        case .pin: return L("设备证书已变化或无法验证。请核对后重新测试连接。","Certificate changed or not verified. Review the device and test again.")
        case .credentials: return L("登录未通过，请检查管理密码。","Sign-in failed. Check the management password.")
        case .loginLimited: return L("设备暂时限制登录，请稍后重试。","The device is temporarily limiting sign-ins. Try again later.")
        case .expired: return L("会话已过期，请重新登录。","Session expired. Sign in again.")
        case .malformed: return L("无法识别设备返回的数据。","Unrecognized device response.")
        case .unsupported: return L("当前固件不支持此操作。","Not supported by this firmware.")
        case .busy: return L("请稍后再试。","Please try again later.")
        case .rejected: return L("未确认操作成功，请检查设备状态。","Could not confirm the change. Check device status.")
        case .keychain: return L("无法访问钥匙串，请检查权限。","Keychain unavailable. Check access permissions.")
        }
    }
}

// Restrict requests to explicit LAN addresses. Never follow a redirect to a different origin.
struct Endpoint: Hashable, Sendable {
    let url: URL
    var secure: Bool { url.scheme == "https" }
    init(_ string: String) throws {
        let raw = string.trimmingCharacters(in:.whitespacesAndNewlines)
        let full = raw.contains("://") ? raw : "https://" + raw
        guard var c = URLComponents(string:full), let host=c.host, ["https","http"].contains(c.scheme),
              c.user == nil, c.password == nil, c.query == nil, c.fragment == nil,
              c.path.isEmpty || c.path == "/", (1...65535).contains(c.port ?? 1),
              !raw.hasSuffix(":"), !raw.contains("%"), let ip = IPv4Address(host),
              ip.debugDescription == host else { throw DeviceError.address }
        let bytes=Array(ip.rawValue)
        guard bytes[0] == 10 || (bytes[0] == 192 && bytes[1] == 168) ||
              (bytes[0] == 172 && (16...31).contains(bytes[1])) else { throw DeviceError.address }
        c.path=""
        guard let url=c.url else { throw DeviceError.address }
        self.url=url
    }
}

struct DeviceIdentity: Equatable, Sendable {
    let endpoint: Endpoint
    let name: String
    let fingerprint: String?
    var key: String? {
        guard endpoint.secure, let fingerprint, !fingerprint.isEmpty else { return nil }
        return endpoint.url.absoluteString + "#" + fingerprint
    }
}

/// These are form defaults, never permission to send a saved password.
/// Only the identity shown when the form was prepared may be submitted.
struct LoginOptions {
    let target: DeviceIdentity?
    var remember: Bool
    private var wantsAutomatic: Bool
    var canRemember: Bool { target?.key != nil }
    var automatic: Bool {
        get { canRemember && remember && wantsAutomatic }
        set { wantsAutomatic = newValue }
    }

    init(target: DeviceIdentity? = nil, savedDevice: Bool = false, autoLogin: Bool = false) {
        self.target = target
        remember = target?.key != nil
        wantsAutomatic = savedDevice ? autoLogin : true
    }
}

enum DeviceDiscovery {
    static func gateway() -> String? {
        guard let store=SCDynamicStoreCreate(nil, "CiFi" as CFString,nil,nil),
              let dict=SCDynamicStoreCopyValue(store,"State:/Network/Global/IPv4" as CFString) as? [String:Any] else { return nil }
        return dict[kSCPropNetIPv4Router as String] as? String
    }

    static func endpoint(manual:String, gateway:String?) throws -> Endpoint {
        if !manual.isEmpty { return try Endpoint(manual) }
        // Do not probe a household gateway when the hotspot is not the default router.
        guard gateway == "172.16.0.1" else { throw DeviceError.unknownDevice }
        return try Endpoint("https://172.16.0.1:9443")
    }
}

protocol DeviceProvider: AnyObject, Sendable {
    func identify() async throws -> DeviceIdentity
    func login(password:String, confirmed:DeviceIdentity) async throws
    func read(details:Bool, traffic:Bool, clients:Bool, manual:Bool) async throws -> DeviceSnapshot
    func capabilities() async -> DeviceCapabilities
    func perform(_ action:DeviceAction) async throws
    func logout() async
    func close()
}
