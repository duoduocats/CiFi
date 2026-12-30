import Foundation

actor Photonicat: DeviceProvider {
    private nonisolated let transport: Transport
    private var identity: DeviceIdentity?
    private var loginToken: String?
    private var sessionToken: String?
    private var authenticated = false
    private var canRestart = false
    private var modes: [DeviceAction] = []
    private var lastModem: Date?
    private var lastStats: Date?
    private var radioCache: [RadioInfo] = []
    private var cachedNetwork: String?
    private var totals: (UInt64?,UInt64?)?
    private var firmware: String?
    private var lastBoard: Date?
    private var modemPageVerified = false
    private var clientEndpoint = PhotonicatDecoder.ClientEndpoint.lan
    private var clientCache: (report: ClientReport, until: Date)?

    init(_ endpoint: Endpoint) { transport=Transport(endpoint) }
    #if TESTING
    init(transport: Transport) { self.transport=transport }
    #endif
    nonisolated func close() { transport.close() }
    deinit { transport.close() }

    func identify() async throws -> DeviceIdentity {
        let login=try await transport.request("/login")
        let html=login.html
        guard login.status == 200,
              AuthenticationService.capture(#"<title>([^<]+)"#,in:html)?.contains("Photonicat 2") == true,
              html.contains("action=\"/login\""), html.contains("name=\"password\""),
              let csrf=AuthenticationService.token(html) else { throw DeviceError.unknownDevice }
        loginToken=csrf
        let device=DeviceIdentity(endpoint:transport.endpoint,name:L("光影猫二代","Photonicat 2"),
                                  fingerprint:transport.fingerprint)
        guard !device.endpoint.secure || device.key != nil else { throw DeviceError.pin }
        identity=device
        return device
    }
    func login(password:String,confirmed:DeviceIdentity) async throws {
        guard !password.isEmpty, confirmed == identity, confirmed.fingerprint == transport.fingerprint,
              let token=loginToken else {throw DeviceError.pin}
        loginToken=nil
        let answer=try await transport.request("/login",body:AuthenticationService.form(password:password,token:token))
        if answer.status == 429 { throw DeviceError.loginLimited }
        guard [302,303].contains(answer.status), answer.location == "/" else {throw DeviceError.credentials}
        let page=try await transport.request("/")
        guard page.status == 200, !page.html.contains("action=\"/login\"") else {throw DeviceError.credentials}
        sessionToken=AuthenticationService.capture(#"name=["']csrf-token["'][^>]*content=["']([^"']+)["']"#,in:page.html)
        authenticated=true
        canRestart=page.html.contains("/system/reboot")
    }
    func logout() async {
        defer { transport.close() }
        if authenticated, let token=sessionToken {
            _ = try? await transport.request("/logout",body:Data("{}".utf8),token:token)
        }
        authenticated=false
        sessionToken=nil
    }
    private func get(_ path:String) async throws -> Data {
        guard authenticated else { throw DeviceError.expired }
        let response=try await transport.request(path)
        switch response.status {
        case 200: return response.data
        case 301,302,303,401: throw DeviceError.expired
        case 403,404: throw DeviceError.unsupported
        default: throw DeviceError.unreachable
        }
    }
    // Optional telemetry failing must not hide a valid battery or signal reading.
    private func optional(_ path:String) async throws -> Data? {
        do { return try await get(path) }
        catch DeviceError.unreachable { return nil }
        catch DeviceError.unsupported { return nil }
        catch DeviceError.expired { return nil }
        catch DeviceError.malformed { return nil }
    }

    // A failed optional read never turns an old list into a fresh online count.
    // Only fall back on unsupported firmware/payloads. A transport failure
    // should not cost a second request or switch to the less current endpoint.
    private func clientReport(manual: Bool) async throws -> ClientReport {
        if !manual, let cache = clientCache, cache.until > Date() { return cache.report }
        var report = ClientReport.unavailable
        do {
            if clientEndpoint == .lan {
                do {
                    let data = try await get(clientEndpoint.rawValue)
                    if let list = PhotonicatDecoder.clients(data, from: .lan) {
                        report = .available(list)
                    }
                } catch DeviceError.unsupported {}
            }
            if report == .unavailable {
                let data = try await get(PhotonicatDecoder.ClientEndpoint.wifi.rawValue)
                if let list = PhotonicatDecoder.clients(data, from: .wifi) {
                    clientEndpoint = .wifi
                    report = .available(list)
                }
            }
        } catch let error as DeviceError where [.unreachable, .unsupported, .malformed, .expired].contains(error) {
            // Wait for the next dashboard to establish session health.
        }
        try Task.checkCancellation()
        let interval = report == .unavailable ? 30 : clientEndpoint.refreshInterval
        clientCache = (report, Date().addingTimeInterval(interval))
        return report
    }

    func read(details:Bool, traffic:Bool, clients:Bool = false, manual:Bool = false) async throws -> DeviceSnapshot {
        let dashboard=try await get("/api/v1/dashboard.json")
        // Treat a returned login form as an expired session, not a bad sample.
        if dashboard.first(where: { ![9,10,13,32].contains($0) }) == UInt8(ascii: "<") {
            let page = String(decoding: dashboard, as: UTF8.self)
            if page.contains("action=\"/login\"") && page.contains("name=\"password\"") {
                throw DeviceError.expired
            }
        }
        let now=Date()
        var stats, modem, board: Data?
        if traffic && (manual || now.timeIntervalSince(lastStats ?? .distantPast) >= 30) {
            lastStats=now
            stats=try await optional("/api/v1/data_stats.json?network_type=mobile")
            totals=nil
        }
        if details && (manual || now.timeIntervalSince(lastModem ?? .distantPast) >= 20) {
            lastModem=now
            modem=try await optional("/api/v1/modem/basic.json")
            radioCache=[]
            if modem != nil && !modemPageVerified && sessionToken != nil {
                if let form=try await optional("/modem") {
                    modemPageVerified=String(decoding:form,as:UTF8.self).contains("/api/v2/modem_advanced.json")
                }
            }
            modes=modemPageVerified ? ControlPlan.available(modem:modem,interfaces:nil).filter{$0 != .restart} : []
        }
        if details && now.timeIntervalSince(lastBoard ?? .distantPast) >= 3600 {
            lastBoard=now
            board=try await optional("/api/v1/system/board.json")
        }
        var snapshot: DeviceSnapshot
        do { snapshot=try PhotonicatDecoder.decode(dashboard:dashboard,stats:stats,modem:modem,board:board) }
        catch { throw DeviceError.malformed }
        if clients { snapshot.clientReport = try await clientReport(manual: manual) }
        if stats != nil {totals=(snapshot.todayBytes,snapshot.monthBytes)}
        if let lastStats, now.timeIntervalSince(lastStats)<90, Calendar.current.isDate(lastStats,inSameDayAs:now) {
            snapshot.todayBytes=totals?.0
            snapshot.monthBytes=totals?.1
        }
        if let version=snapshot.firmware {firmware=version}
        snapshot.firmware=firmware
        if snapshot.name == nil {snapshot.name=identity?.name}
        if cachedNetwork != snapshot.network { radioCache=[];cachedNetwork=snapshot.network }
        if modem != nil {radioCache=snapshot.radios}
        else if let lastModem, now.timeIntervalSince(lastModem)<45, !radioCache.isEmpty { snapshot.radios=radioCache }
        if !radioCache.isEmpty {snapshot.radioSampleTime=lastModem}
        return snapshot
    }

    func capabilities() -> DeviceCapabilities {
        guard authenticated,sessionToken != nil, transport.endpoint.secure else {return DeviceCapabilities()}
        return DeviceCapabilities(actions:modes + (canRestart ? [.restart] : []))
    }
    func perform(_ action:DeviceAction) async throws {
        guard capabilities().actions.contains(action),let token=sessionToken else { throw DeviceError.unsupported }
        let fresh = action == .restart ? nil : try await get("/api/v1/modem/basic.json")
        let plan=try ControlPlan.make(action,modem:fresh,interfaces:nil)
        try Task.checkCancellation()
        let response=try await transport.request(plan.path,body:plan.body,token:token)
        guard response.status == 200, let root=try? JSONSerialization.jsonObject(with:response.data) as? [String:Any],
              root["status"] as? String == "ok" else { throw DeviceError.rejected }
        if action == .restart {return}
        lastModem=nil
        for _ in 0..<4 {
            try await Task.sleep(for:.seconds(3))
            if ControlPlan.confirmed(action,modem:try await get("/api/v1/modem/basic.json"),interfaces:nil) {return}
        }
        throw DeviceError.rejected
    }
}
