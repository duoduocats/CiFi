import AppKit

// This protocol is registered on an ephemeral TESTING session only and matches every URL.
private final class LocalFixture: URLProtocol {
    private static let lock = NSLock()
    private static var requests: [String] = []
    static var clientRequests: [String] { lock.withLock { requests } }
    override class func canInit(with request: URLRequest) -> Bool {true}
    override class func canonicalRequest(for request: URLRequest) -> URLRequest {request}
    override func stopLoading(){}
    override func startLoading() {
        let u=request.url!
        precondition(["192.168.77.8","192.168.77.9","192.168.77.10","192.168.77.11","192.168.77.12"].contains(u.host))
        let text:String,status:Int
        var headers=[String:String]()
        switch (request.httpMethod,u.path) {
        case ("GET","/login"):
            text = #"<title>Login | Photonicat 2 - Test</title><form action="/login"><input name="csrf_token" value="fake"><input name="password"></form>"#
            status=200
        case ("POST","/login"):
            text=""
            if u.host == "192.168.77.11" { status=429 }
            else { status=302;headers["Location"]="/" }
        case ("GET","/"):
            text = #"<meta name="csrf-token" content="fixture">"#
            status=200
        case ("GET","/api/v1/dashboard.json"):
            status=200
            if u.host == "192.168.77.12" {
                text = #" <form action="/login"><input name="password"></form>"#
            } else {
                text = #"{"charge_percent":78,"modem_signal_strength":60,"cell_tech":"5G","connection":"mobile"}"#
            }
        case ("GET","/api/v1/lan_clients.json"):
            Self.lock.withLock { Self.requests.append("lan") }
            if u.host == "192.168.77.8" {
                status=200;text = #"{"devices":[{"mac":"02:00:00:00:00:01","wifi":true}]}"#
            } else {
                status = u.host == "192.168.77.9" ? 404 : 500
                text = "{}"
            }
        case ("GET","/api/v1/wifi_clients.json"):
            Self.lock.withLock { Self.requests.append("wifi") }
            precondition(u.host == "192.168.77.9")
            status=200;text = #"{"devices":[{"mac":"02:00:00:00:00:02","name":"Mobile"}]}"#
        case ("GET","/api/v1/data_stats.json"):
            precondition(u.query=="network_type=mobile")
            status=200;text = #"{"today_used":123456,"month_used":2345678}"#
        case ("GET","/api/v1/modem/basic.json"):
            status=401;text = "{}"
        case ("GET","/api/v1/system/board.json"):
            status=404;text = "{}"
        default: preconditionFailure("Unexpected route or write")
        }
        client?.urlProtocol(self,didReceive:HTTPURLResponse(url:u,statusCode:status,httpVersion:"HTTP/1.1",headerFields:headers)!,cacheStoragePolicy:.notAllowed)
        client?.urlProtocol(self,didLoad:Data(text.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@main struct Checks {
    @MainActor static func main() async throws {
        try await testUpdateReleases()
        try await testUpdateManager()
        testStatusLayout()
        try testDecoder()
        try testClientList()
        try testTraffic()
        try testControls()
        testAlerts()
        for bad in ["","https://google.com","10.0.0.1:0","https://172.43.0.5","192.168.1.3?a=1","http://127.0.0.1","file:///dev/null","https://user@10.0.0.1","https://10.0.0.1/log"] {
            precondition((try? Endpoint(bad)) == nil)
        }
        let route=try DeviceDiscovery.endpoint(manual:"",gateway:"172.16.0.1")
        precondition(route.secure && route.url.port == 9443)
        precondition((try? DeviceDiscovery.endpoint(manual:"",gateway:"192.168.77.1")) == nil)
        let same=DeviceIdentity(endpoint:route,name:"Test",fingerprint:"A")
        precondition(same.key != DeviceIdentity(endpoint:route,name:"Test",fingerprint:"B").key)
        let http=try Endpoint("http://192.168.77.8/")
        precondition(DeviceIdentity(endpoint:http,name:"Test",fingerprint:"A").key == nil)
        let form=AuthenticationService.form(password:"a+ &汉",token:"fake",now:Date(timeIntervalSince1970:60))
        let fields=String(decoding:form,as:UTF8.self)
        precondition(fields.contains("a%2B%20%26%E6%B1%89") && fields.contains("dtt=60000") && !fields.contains("remember_login"))
        try await testManualLogin()
        let t=Date()
        let limitedTransport=Transport(try Endpoint("http://192.168.77.11"))
        limitedTransport.testProtocol=LocalFixture.self
        let limited=Photonicat(transport:limitedTransport)
        let limitedIdentity=try await limited.identify()
        do {
            try await limited.login(password:"synthetic",confirmed:limitedIdentity)
            preconditionFailure("Device-side limit not honored")
        } catch DeviceError.loginLimited {}
        limited.close()
        let expiredTransport=Transport(try Endpoint("http://192.168.77.12"))
        expiredTransport.testProtocol=LocalFixture.self
        let expired=Photonicat(transport:expiredTransport)
        let expiredIdentity=try await expired.identify()
        try await expired.login(password:"synthetic",confirmed:expiredIdentity)
        do {
            _ = try await expired.read(details:false, traffic:false)
            preconditionFailure("Expected login page to invalidate the session")
        } catch DeviceError.expired {}
        expired.close()

        let session=Transport(http)
        session.testProtocol=LocalFixture.self
        let provider=Photonicat(transport:session)
        let observed=try await provider.identify()
        do {try await provider.login(password:"synthetic",confirmed:same);fatalError("Accepted wrong device")} catch DeviceError.pin {}
        try await provider.login(password:"synthetic",confirmed:observed)
        let live=try await provider.read(details:true,traffic:true)
        let caps=await provider.capabilities()
        precondition(live.battery==78 && live.signalBars==3 && live.todayBytes==123456 && caps.actions.isEmpty)
        precondition(live.clientReport == .notRequested && LocalFixture.clientRequests.isEmpty)
        let first = try await provider.read(details:true,traffic:false,clients:true)
        let second = try await provider.read(details:true,traffic:false,clients:true)
        precondition(first.connectedCount == 1 && second.clientReport == first.clientReport)
        precondition(LocalFixture.clientRequests == ["lan"])
        let hidden = try await provider.read(details:true,traffic:false,clients:false)
        precondition(hidden.clientReport == .notRequested)
        provider.close()
        for host in [9,10] {
            let transport = Transport(try Endpoint("http://192.168.77.\(host)"))
            transport.testProtocol = LocalFixture.self
            let fallback = Photonicat(transport:transport)
            let identity = try await fallback.identify()
            try await fallback.login(password:"synthetic",confirmed:identity)
            let sample = try await fallback.read(details:false,traffic:false,clients:true)
            if host == 9 {
                precondition(sample.connectedCount == 1)
                _ = try await fallback.read(details:false,traffic:false,clients:true)
                precondition(LocalFixture.clientRequests == ["lan","lan","wifi"])
                _ = try await fallback.read(details:false,traffic:false,clients:true,manual:true)
                precondition(LocalFixture.clientRequests == ["lan","lan","wifi","wifi"])
            } else {
                precondition(sample.clientReport == .unavailable && sample.connectedCount == nil)
                precondition(sample.battery == 78 && sample.signalBars == 3)
                precondition(LocalFixture.clientRequests == ["lan","lan","wifi","wifi","lan"])
                _ = try await fallback.read(details:false,traffic:false,clients:true,manual:true)
                precondition(LocalFixture.clientRequests == ["lan","lan","wifi","wifi","lan","lan"])
            }
            fallback.close()
        }
        print("Passed: client list, DHCP separation, fallback, request budget, unavailable vs empty.")
        for _ in 0..<100 {
            let q=Transport(http)
            q.testProtocol=LocalFixture.self
            async let reply = try? q.request("/login")
            q.close()
            _ = await reply
        }
        var p=Preferences()
        precondition(DeviceMonitor.interval(p,expanded:true,failures:0)==2 && DeviceMonitor.interval(p,expanded:false,failures:0)==30)
        precondition(DeviceMonitor.interval(p,expanded:false,failures:999)==300)
        let a=StatusImage.draw(live,speed:nil,preferences:p)
        var v=live;v.battery=100;v.charging=true;v.network="4G"
        let b=StatusImage.draw(v,speed:nil,preferences:p)
        precondition(a.isTemplate && a.size.height==18 && a.size==b.size && b.representations.count==2)
        p.compact=true
        precondition(StatusImage.draw(v,speed:nil,preferences:p).size.width<a.size.width)
        let data=try JSONEncoder().encode(p)
        precondition(!String(decoding:data,as:UTF8.self).contains("synthetic"))
        var engine=AlertEngine()
        p.enabledAlerts=[.weakSignal]
        v.online=true
        v.radios=[RadioInfo(technology:"NR",rsrp:-123)]
        v.radioSampleTime=t
        for i in 0..<10 {
            precondition(engine.observe(v,reachable:true,preferences:p,now:t.addingTimeInterval(Double(i))).isEmpty)
        }
        v.radioSampleTime=t.addingTimeInterval(21)
        precondition(engine.observe(v,reachable:true,preferences:p,now:t.addingTimeInterval(21)) == [.weakSignal])
        print("CiFi passed: telemetry, counters, controls, eight alerts, discovery, identity, login flow, retries, cancellation races, adaptive polling, template icons.")
    }
}
