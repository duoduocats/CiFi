import SwiftUI
import ServiceManagement

@MainActor final class AppModel: ObservableObject {
    @Published var preferences: Preferences {
        didSet {
            guard !preview else {return}
            store?.save(preferences)
            if preferences.enabledAlerts != oldValue.enabledAlerts {notifications.reset()}
            if preferences.openInterval != oldValue.openInterval || preferences.closedInterval != oldValue.closedInterval {
                if isConnected && work == nil {schedule()}
            }
        }
    }
    let updater: UpdateManager
    @Published var section: SettingsSection = .general
    @Published private(set) var snapshot: DeviceSnapshot?
    @Published var rates: [SpeedSample] = []
    @Published private(set) var identity: DeviceIdentity?
    @Published private(set) var address=""
    @Published private(set) var capabilities=DeviceCapabilities()
    @Published private(set) var statusText=L("正在查找设备","Looking for device")
    @Published private(set) var busy=false
    @Published private(set) var isRefreshing=false
    @Published private(set) var lastUpdate:Date?
    @Published private(set) var actionMessage:String?
    @Published private(set) var errorText:String?
    @Published private(set) var notificationStatus=L("尚未检查权限","Not checked")
    @Published private(set) var launchAtLogin=false
    @Published private var savedKey:String?
    private let preview:Bool
    private let monitor=DeviceMonitor()
    private let network=NetworkMonitor()
    private let store: SettingsStore?
    private let makeProvider: (Endpoint) -> any DeviceProvider
    private let notifications=NotificationService()
    private var traffic=TrafficStatistics()
    private var provider:(any DeviceProvider)?
    private var work:Task<Void,Never>?
    private var epoch=0
    private var sleeping=false
    private var prompted=false
    @Published private(set) var retryingRead = false
    private var signedIn=false
    private var restartKey:String?
    private var lastReauthentication = Date.distantPast
    private var autoSuppressed=false
    private var waitingForReconnect=false
    var presentDevice:(()->Void)?
    var hasPassword:Bool {savedKey != nil}
    var isConnected:Bool {snapshot != nil}
    var canLogin:Bool {identity != nil && (!signedIn || isConnected)}
    // An authenticated but temporarily unreadable session still supports logout.
    var hasSession: Bool { signedIn || isConnected }
    private var pinnedSession: Bool { signedIn && identity?.key != nil && provider != nil }
    var needsLogin:Bool {canLogin && !isConnected}
    var deviceLabel:String? {identity?.name}
    var isTrusted:Bool {savedKey != nil && savedKey == identity?.key}
    var menuImage:NSImage { StatusImage.draw(snapshot,speed:rates.last,preferences:preferences) }

    init(preview sample:DeviceSnapshot?=nil) {
        let settings = sample == nil ? SettingsStore() : nil
        store = settings
        makeProvider = { Photonicat($0) }
        preview=sample != nil
        updater=UpdateManager(preview:sample != nil)
        preferences=settings?.load() ?? Preferences()
        if let sample {
            snapshot=sample;lastUpdate=Date()
            statusText=L("预览","Preview")
        } else {
            savedKey=UserDefaults.standard.string(forKey:"savedDevice")
            launchAtLogin=SMAppService.mainApp.status == .enabled
        }
    }
    #if TESTING
    // Exercise the real login state machine without loading or writing preferences.
    init(testDevice: DeviceIdentity, makeProvider: @escaping (Endpoint) -> any DeviceProvider) {
        self.makeProvider = makeProvider
        store = nil
        preview = false
        updater = UpdateManager(preview: true)
        preferences = Preferences(manualAddress: testDevice.endpoint.url.absoluteString)
        identity = testDevice
        address = testDevice.endpoint.url.absoluteString
        statusText = L("等待登录", "Sign in to continue")
    }
    #endif

    func start() {
        guard !preview else {return}
        network.start(change:{[weak self] in self?.networkChanged()},sleep:{[weak self] in self?.sleep()},wake:{[weak self] in self?.wake()})
        Task {notificationStatus=await notifications.status()}
        refresh()
    }
    func setLaunchAtLogin(_ on:Bool) {
        guard !preview else {return}
        do {
            if on {try SMAppService.mainApp.register()} else {try SMAppService.mainApp.unregister()}
            launchAtLogin=SMAppService.mainApp.status == .enabled
            if SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
        } catch {errorText=L("请在系统设置的登录项中检查 CiFi。","Check CiFi under Login Items in System Settings.")}
    }
    func requestNotifications(){
        guard !preview else {return}
        Task { notificationStatus=await notifications.request() }
    }
    func connectSettings(){section = .device;presentDevice?()}
    func openAdmin(){
        if let url=try? Endpoint(address).url {NSWorkspace.shared.open(url)}
    }
    func resetPreferences(){
        guard !preview else {return}
        if launchAtLogin {setLaunchAtLogin(false)}
        restartKey=nil
        preferences=Preferences()
        updater.resetPreferences()
        notifications.reset()
        networkChanged(reset: true)
    }
    private func clearData(){
        snapshot=nil;capabilities=DeviceCapabilities();rates=[];traffic.reset();lastUpdate=nil
    }
    private func invalidate(keepSession: Bool = false){
        epoch += 1
        monitor.cancel()
        work?.cancel();work=nil
        if !keepSession {
            provider?.close();provider=nil
            signedIn=false;identity=nil
        }
        isRefreshing=false;busy=false;retryingRead=false
        actionMessage=nil
        clearData()
    }
    func stop(){sleeping=true;updater.stop();invalidate()}
    func sleep(){
        updater.suspend()
        sleeping=true
        // Discard old readings and work, but not the in-memory TLS-bound session.
        invalidate(keepSession: pinnedSession && !busy)
    }
    func wake(){
        updater.resume()
        sleeping=false
        networkChanged()
    }
    func networkChanged(reset: Bool = false){
        guard !sleeping else {return}
        if pinnedSession && !reset {
            // NWPathMonitor also fires for routing changes unrelated to the hotspot.
            // Never cancel or replay a device action on a path update.
            guard work == nil else {return}
            if !isConnected {statusText=L("重新检查网络","Checking network")}
        } else {
            invalidate()
            monitor.reset()
            statusText=L("重新检查网络","Checking network")
        }
        monitor.schedule(1.3){[weak self] in self?.refresh()}
    }
    func panel(_ visible:Bool){
        monitor.expanded=visible
        guard !preview,!sleeping,work == nil else {return}
        if visible && (hasSession || identity == nil) {refresh()}
        else if hasSession {schedule()}
    }
    private func schedule(){
        guard !sleeping, !preview else {return}
        let delay=DeviceMonitor.interval(preferences,expanded:monitor.expanded,failures:monitor.failures)
        monitor.schedule(delay){[weak self] in self?.refresh()}
    }
    func testConnection(_ input:String){
        guard !preview,!busy else {return}
        do {
            let normalized = input.isEmpty ? "" : try Endpoint(input).url.absoluteString
            if hasSession && normalized == preferences.manualAddress {
                refresh(manual:true)
                return
            }
            invalidate();monitor.reset()
            restartKey=nil
            if normalized != preferences.manualAddress { notifications.reset() }
            preferences.manualAddress=normalized
            autoSuppressed=false
            refresh(manual:true)
        } catch {errorText=DeviceError.address.localizedDescription}
    }

    private func run(blocking:Bool=false,_ op:@escaping @MainActor () async throws -> Void) {
        guard !preview,!sleeping,work == nil else {return}
        monitor.cancel()
        busy=blocking;isRefreshing=true;errorText=nil
        waitingForReconnect=false
        let id=epoch
        work=Task { [weak self] in
            guard let self, id == epoch else {return}
            do {try await op()}
            catch {
                guard id==epoch,!Task.isCancelled else {return}
                handle(error as? DeviceError ?? .unreachable)
            }
            guard id==epoch else {return}
            busy=false;isRefreshing=false;work=nil
            if signedIn || identity == nil || waitingForReconnect {schedule()}
            else if !prompted {prompted=true;connectSettings()}
        }
    }

    func refresh(manual: Bool = false){
        guard !preview,!sleeping,work == nil else {return}
        run { [self] in
            let manualAddress = preferences.manualAddress
            let gateway = manualAddress.isEmpty ? DeviceDiscovery.gateway() : nil
            if pinnedSession && manualAddress.isEmpty && gateway == nil {
                // On wake the default route can lag the interface. No request
                // should leave this Mac until a usable route is present.
                throw DeviceError.unreachable
            }
            let endpoint=try DeviceDiscovery.endpoint(manual:manualAddress,gateway:gateway)
            if signedIn, let provider {
                // Never carry a session to another management origin. The existing
                // transport also checks the original TLS pin on new connections.
                guard endpoint == identity?.endpoint else { throw DeviceError.unknownDevice }
                try await poll(provider,manual:manual)
                return
            }
            address=endpoint.url.absoluteString
            provider?.close()
            let source=makeProvider(endpoint)
            provider=source
            let verified=try await source.identify()
            try Task.checkCancellation()
            identity=verified
            statusText=L("等待登录","Sign in to continue")
            if hasPassword && !isTrusted {
                errorText=L("设备身份与已保存的记录不同，请重新核对。","Device identity differs from the saved one. Review it before signing in.")
                return
            }
            guard isTrusted, let key=verified.key, preferences.autoLogin, manual || !autoSuppressed else {return}
            // Only unattended reconnects wait. An explicit test or opt-in is a single attempt.
            guard manual || Date().timeIntervalSince(lastReauthentication) >= 30 else {
                // Keep the verified sign-in form accessible during background backoff.
                waitingForReconnect=true
                statusText=L("等待自动重连","Waiting to reconnect")
                monitor.failed()
                return
            }
            busy=true
            statusText=L("正在访问钥匙串","Accessing Keychain")
            guard let password=try await Task.detached(priority:.userInitiated,operation:{
                try KeychainService.password(for:key)
            }).value else {throw DeviceError.keychain}
            try Task.checkCancellation()
            lastReauthentication=Date()
            try await authenticate(password,source:source,identity:verified,save:false)
        }
    }
    func setAutoLogin(_ enabled:Bool) {
        guard !preview,!busy,isTrusted else {return}
        preferences.autoLogin=enabled
        if enabled {
            autoSuppressed=false
            if !isConnected { refresh(manual:true) }
        }
    }
    var loginOptions: LoginOptions {
        LoginOptions(target: identity, savedDevice: isTrusted, autoLogin: preferences.autoLogin)
    }
    @discardableResult
    func login(password:String, options:LoginOptions) -> Bool {
        // A user submission never inherits a timer from a previous password,
        // a cancelled Keychain prompt or another device. Still serialize logins.
        guard !preview, !sleeping, !busy, !password.isEmpty,
              let verified = identity, options.target == verified else { return false }
        // A new session avoids submitting an old login page or an expired form token.
        invalidate()
        identity=verified
        let source=makeProvider(verified.endpoint)
        provider=source
        run(blocking:true) { [self] in
            let current=try await source.identify()
            try Task.checkCancellation()
            guard current == verified else {identity=current;throw DeviceError.pin}
            try await authenticate(password,source:source,identity:current,
                                   save:options.canRemember && options.remember, automatic:options.automatic)
        }
        return true
    }
    private func authenticate(_ password:String,source:any DeviceProvider,identity:DeviceIdentity,save:Bool,automatic:Bool?=nil) async throws {
        busy=true;statusText=L("正在登录","Signing in")
        try await source.login(password:password,confirmed:identity)
        try Task.checkCancellation()
        do {
            try await poll(source)
        } catch DeviceError.expired {
            // A redirect alone is not evidence of a valid session.
            throw DeviceError.credentials
        }
        try Task.checkCancellation()
        signedIn=true
        autoSuppressed=false
        if let automatic {
            do {
                if save, let key=identity.key {
                    try KeychainService.save(password,for:key)
                    if let old=savedKey,old != key {try KeychainService.remove(for:old)}
                    savedKey=key;UserDefaults.standard.set(key,forKey:"savedDevice")
                    preferences.rememberPassword=true
                    preferences.autoLogin=automatic
                } else {preferences.autoLogin=false}
            } catch {
                preferences.autoLogin=false;errorText=DeviceError.keychain.localizedDescription
            }
        }
    }
    private func poll(_ source:any DeviceProvider, manual:Bool=false) async throws {
        let view=monitor.expanded
        let data=try await source.read(details:view || preferences.enabledAlerts.contains(.weakSignal),
                                       traffic:view || preferences.fields.contains(.today) || preferences.enabledAlerts.contains(.traffic),
                                       clients:view, manual:manual)
        let enabled=await source.capabilities()
        try Task.checkCancellation()
        let now=Date()
        if data != snapshot {snapshot=data}
        traffic.ingest(data,at:now);rates=traffic.rates
        if capabilities != enabled {capabilities=enabled}
        lastUpdate=now;monitor.reset()
        if retryingRead { retryingRead=false }
        statusText=L("已连接","Connected")
        if let restartKey {
            if identity?.key == restartKey {actionMessage=L("已重新连接","Reconnected")}
            self.restartKey=nil
        }
        notifications.observe(data,reachable:true,preferences:preferences,now:now)
    }
    private func handle(_ error:DeviceError){
        let hadSession=signedIn
        if pinnedSession && (error == .unreachable || error == .malformed) {
            // A failed status GET is not evidence of a failed login. Keep the
            // session, never display old speeds, and bound stale data to one retry.
            monitor.failed()
            retryingRead=true
            errorText=error.localizedDescription
            let recent = lastUpdate.map { (0...45).contains(Date().timeIntervalSince($0)) } ?? false
            if monitor.failures == 1 && recent && snapshot != nil {
                rates=[];traffic.reset();capabilities=DeviceCapabilities()
                statusText=L("上次读数 · 重试中","Last reading · Retrying")
            } else {
                clearData()
                statusText=L("正在重连设备","Reconnecting to device")
            }
            if error == .unreachable {
                notifications.observe(nil,reachable:false,preferences:preferences,now:Date())
            }
            return
        }
        retryingRead=false
        signedIn=false
        clearData()
        provider?.close();provider=nil
        errorText=error.localizedDescription;statusText=error.localizedDescription
        switch error {
        case .credentials, .loginLimited:
            autoSuppressed=true
            preferences.autoLogin=false
        case .keychain:
            // No password reached the device. Stop background prompts until an
            // explicit retry, preserving the user's automatic login preference.
            autoSuppressed=true
        case .expired:
            if Date().timeIntervalSince(lastReauthentication)<60 {
                // Suppress an automatic login loop, not the user's preference.
                autoSuppressed=true
            }
            lastReauthentication=Date.distantPast
            identity=nil;monitor.reset()
            statusText=L("会话已过期","Session expired")
        case .pin:
            autoSuppressed=true
            identity=nil;monitor.failed()
        case .unknownDevice,.address:
            identity=nil;address=preferences.manualAddress;monitor.failed()
        default:
            identity=nil;monitor.failed()
        }
        if error == .unreachable && (hadSession || monitor.failures > 0) {
            notifications.observe(nil,reachable:false,preferences:preferences,now:Date())
        }
    }
    func logout(){
        guard !preview else {return}
        restartKey=nil
        let old=provider
        provider=nil
        invalidate();notifications.reset()
        preferences.autoLogin=false;autoSuppressed=true
        statusText=L("已退出","Signed out")
        Task {await old?.logout()}
        refresh()
    }
    func forgetPassword(){
        guard !preview else {return}
        do {
            try KeychainService.clearAll()
            savedKey=nil;UserDefaults.standard.removeObject(forKey:"savedDevice")
            preferences.autoLogin=false;preferences.rememberPassword=false
        } catch {errorText=DeviceError.keychain.localizedDescription}
    }

    // The panel confirms the action and rechecks the identity before dispatch.
    func perform(_ action:DeviceAction){
        guard !preview,!busy,isConnected,let source=provider,capabilities.actions.contains(action) else {return}
        epoch += 1;work?.cancel();work=nil
        actionMessage=L("正在执行…","Working…")
        run(blocking:true) { [self] in
            do {
                try await source.perform(action)
                try Task.checkCancellation()
                if action == .restart {
                    restartKey=identity?.key
                    actionMessage=L("已接受重启请求，等待设备重新连接","Restart accepted. Waiting to reconnect.")
                    signedIn=false;identity=nil;provider=nil;source.close();clearData();monitor.failed()
                } else {
                    actionMessage=L("设备已保存网络偏好","Network preference saved")
                    try await poll(source)
                }
            } catch {
                try Task.checkCancellation()
                actionMessage=L("未确认执行结果，请检查设备","Change not confirmed. Check the device.")
                if let e=error as? DeviceError, e != .rejected && e != .unsupported {throw e}
            }
        }
    }
}
