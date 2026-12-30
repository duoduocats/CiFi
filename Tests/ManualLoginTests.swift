import Foundation

// Scripted outcomes only. No real Keychain, HTTP session or device is involved.
private actor LoginFixture: DeviceProvider {
    let identity: DeviceIdentity
    private var outcomes: [DeviceError]
    private var readFailures: [DeviceError] = []
    func failReads(_ errors:[DeviceError]) { readFailures = errors }
    private(set) var submissions = 0
    private(set) var reads = [Bool]()

    init(_ identity: DeviceIdentity, failures: [DeviceError]) {
        self.identity = identity
        outcomes = failures
    }
    func identify() async throws -> DeviceIdentity { identity }
    func login(password:String, confirmed:DeviceIdentity) async throws {
        precondition(confirmed == identity)
        submissions += 1
        if !outcomes.isEmpty { throw outcomes.removeFirst() }
    }
    func read(details:Bool, traffic:Bool, clients:Bool, manual:Bool) async throws -> DeviceSnapshot {
        reads.append(manual)
        if !readFailures.isEmpty { throw readFailures.removeFirst() }
        return DeviceSnapshot(battery:69, down:1024, up:128)
    }
    func capabilities() async -> DeviceCapabilities { DeviceCapabilities() }
    func perform(_ action:DeviceAction) async throws { preconditionFailure("Unexpected device control") }
    func logout() async {}
    nonisolated func close() {}
}

@MainActor func testManualLogin() async throws {
    let identity = DeviceIdentity(endpoint:try Endpoint("https://192.168.77.8"), name:"Fixture", fingerprint:"A")
    let fixture = LoginFixture(identity, failures:[.keychain, .credentials])
    let model = AppModel(testDevice:identity) { _ in fixture }
    defer { model.stop() }
    var first = model.loginOptions
    precondition(first.remember && first.automatic && first.target == identity)
    first.remember = false
    precondition(!first.automatic)
    first.remember = true
    precondition(first.automatic)
    first.automatic = false
    precondition(first.remember && !first.automatic)
    let disabled = LoginOptions(target:identity, savedDevice:true, autoLogin:false)
    precondition(disabled.remember && !disabled.automatic)
    let enabled = LoginOptions(target:identity, savedDevice:true, autoLogin:true)
    precondition(enabled.remember && enabled.automatic)
    let http = DeviceIdentity(endpoint:try Endpoint("http://192.168.77.8"), name:"Fixture", fingerprint:nil)
    let oneTime = LoginOptions(target:http)
    precondition(!oneTime.canRemember && !oneTime.remember && !oneTime.automatic)
    precondition(!model.login(password:"fixture",options:oneTime), "A stale device must be rejected")
    func submit() -> Bool {
        var options = model.loginOptions
        options.remember = false
        return model.login(password:"fixture",options:options)
    }
    func settle(_ app:AppModel) async throws {
        for _ in 0..<200 {
            if !app.isRefreshing { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        preconditionFailure("Login did not settle")
    }
    model.preferences.autoLogin = true
    precondition(!model.login(password:"fixture",options:LoginOptions()))
    precondition(submit() && !submit(), "A double click must dispatch only once")
    try await settle(model)
    precondition(model.errorText == DeviceError.keychain.localizedDescription && model.preferences.autoLogin)
    precondition(submit(), "Keychain cancellation must not delay manual input")
    try await settle(model)
    precondition(model.errorText == DeviceError.credentials.localizedDescription && !model.preferences.autoLogin)
    precondition(submit(), "A corrected password must be accepted immediately")
    try await settle(model)
    precondition(model.isConnected && model.errorText == nil)
    model.testConnection(identity.endpoint.url.absoluteString)
    try await settle(model)
    let submissions = await fixture.submissions
    let reads = await fixture.reads
    precondition(submissions == 3 && reads == [false,true], "Re-test must reuse a working session")

    // Keep two independent clients open. No Keychain reads, writes or HTTP.
    let laptop = LoginFixture(identity, failures:[])
    let peer = AppModel(testDevice:identity) { _ in laptop }
    defer { peer.stop() }
    var once = peer.loginOptions
    once.remember = false
    precondition(peer.login(password:"fixture", options:once))
    try await settle(peer)
    let stamp = peer.lastUpdate
    precondition(peer.isConnected && !peer.rates.isEmpty && stamp != nil)
    await laptop.failReads([.unreachable])
    peer.refresh()
    model.refresh()
    try await settle(peer)
    try await settle(model)
    precondition(model.isConnected && !model.retryingRead)
    precondition(peer.retryingRead && peer.lastUpdate == stamp && peer.rates.isEmpty && peer.snapshot?.battery == 69)
    peer.refresh()
    try await settle(peer)
    precondition(peer.isConnected && !peer.retryingRead && peer.errorText == nil)
    peer.networkChanged()
    precondition(peer.isConnected && !peer.needsLogin)
    peer.refresh()
    try await settle(peer)
    peer.sleep()
    precondition(!peer.isConnected && !peer.needsLogin)
    peer.wake()
    peer.refresh()
    try await settle(peer)
    precondition(peer.isConnected)
    await laptop.failReads([.malformed, .unreachable])
    for _ in 0..<2 {
        peer.refresh()
        try await settle(peer)
    }
    precondition(peer.snapshot == nil && peer.retryingRead && !peer.needsLogin)
    peer.refresh()
    try await settle(peer)
    precondition(peer.isConnected && !peer.retryingRead)
    let peerLogins = await laptop.submissions
    precondition(peerLogins == 1, "Reusing a valid session must not submit another password")
    await laptop.failReads([.expired])
    peer.refresh()
    try await settle(peer)
    precondition(!peer.hasSession && !peer.retryingRead && model.isConnected)
    let previousReads = await fixture.reads
    model.preferences.manualAddress = "https://192.168.77.9"
    model.refresh()
    try await settle(model)
    let currentReads = await fixture.reads
    precondition(previousReads == currentReads && !model.hasSession)
    let cleartext = LoginFixture(http, failures:[])
    let insecure = AppModel(testDevice:http) { _ in cleartext }
    defer { insecure.stop() }
    precondition(insecure.login(password:"fixture",options:insecure.loginOptions))
    try await settle(insecure)
    precondition(insecure.isConnected)
    insecure.networkChanged()
    precondition(!insecure.hasSession && insecure.snapshot == nil)
    print("Passed: separate clients, transient failures, path changes, wake, session expiry, changed endpoint and HTTP isolation.")

    let changed = LoginFixture(DeviceIdentity(endpoint:identity.endpoint,name:identity.name,fingerprint:"B"), failures:[])
    let mismatch = AppModel(testDevice:identity) { _ in changed }
    defer { mismatch.stop() }
    var noStore = mismatch.loginOptions
    noStore.remember = false
    precondition(mismatch.login(password:"fixture",options:noStore))
    try await settle(mismatch)
    let attempts = await changed.submissions
    precondition(attempts == 0 && mismatch.errorText == DeviceError.pin.localizedDescription)
    print("Passed: immediate manual retry, single login, certificate mismatch, reuse connected session.")
}
