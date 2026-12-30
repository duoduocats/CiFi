import AppKit
import SwiftUI

// Approximate field guidance. Ratings never replace a device reading or
// infer a connection speed. See Teltonika's Mobile Signal Strength Recommendations.
enum RadioGrade {
    case excellent, good, fair, poor

    fileprivate var title: String {
        switch self {
        case .excellent: L("优秀", "Excellent")
        case .good: L("良好", "Good")
        case .fair: L("一般", "Fair")
        case .poor: L("较差", "Poor")
        }
    }
}

enum RadioMetric: String, CaseIterable {
    case rsrp = "RSRP", rsrq = "RSRQ", sinr = "SINR", rssi = "RSSI"

    func grade(_ value: Double) -> RadioGrade? {
        guard value.isFinite else { return nil }
        let thresholds: (Double, Double, Double)
        switch self {
        case .rsrp: thresholds = (-80, -90, -100)
        case .rsrq: thresholds = (-10, -15, -20)
        case .sinr: thresholds = (20, 13, 0)
        case .rssi: thresholds = (-65, -75, -85)
        }
        if value >= thresholds.0 { return .excellent }
        if value >= thresholds.1 { return .good }
        if value >= thresholds.2 { return .fair }
        return .poor
    }

    fileprivate var unit: String { self == .rsrp || self == .rssi ? "dBm" : "dB" }

    fileprivate var hint: String {
        switch self {
        case .rsrp: L("参考信号接收功率，越接近零通常越强。", "Reference signal power. Closer to zero usually means stronger reception.")
        case .rsrq: L("参考信号接收质量，数值越高通常越好。", "Reference signal quality. Higher values generally indicate clearer reception.")
        case .sinr: L("信号与干扰加噪声的比值，越高越好。", "Ratio of signal to interference and noise. Higher is better.")
        case .rssi: L("接收总功率，包含干扰和噪声。", "Total received power, including interference and noise.")
        }
    }

    fileprivate func reading(_ radio: RadioInfo) -> Double? {
        switch self {
        case .rsrp: radio.rsrp
        case .rsrq: radio.rsrq
        case .sinr: radio.sinr
        case .rssi: radio.rssi
        }
    }
}

private enum PanelStyle {
    static let width: CGFloat = 350
    static let inset: CGFloat = 18
    static let number = Font.system(size: 31, weight: .semibold, design: .rounded).monospacedDigit()
    static let detail = Font.system(size: 13, weight: .medium)
    static let caption = Font.system(size: 12)
    static let up = CiFiStyle.teal
    static let down = CiFiStyle.accent

    static var rule: some View {
        Divider().overlay(CiFiStyle.line).accessibilityHidden(true)
    }

    static func decimal(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...1)))
    }

    static func duration(_ seconds: TimeInterval?) -> String? {
        guard let seconds, seconds.isFinite, (0...3_155_760_000).contains(seconds) else { return nil }
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .abbreviated
        formatter.allowedUnits = seconds < 60 ? [.second] : [.day, .hour, .minute]
        formatter.maximumUnitCount = 2
        return formatter.string(from: seconds)
    }
}

@MainActor
struct DevicePanel: View {
    @ObservedObject var model: AppModel
    let settings: () -> Void
    let quit: () -> Void

    @State private var section: Section?
    @State private var measuredHeight: CGFloat = 240
    @State private var pending: DeviceAction?
    @State private var pendingIdentity: DeviceIdentity?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    private enum Section: Hashable { case clients, signal, network }

    init(model: AppModel, settings: @escaping () -> Void, quit: @escaping () -> Void, showClients: Bool = false) {
        self.model = model
        self.settings = settings
        self.quit = quit
        _section = State(initialValue: showClients ? .clients : nil)
    }

    private func toggle(_ key: Section) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
            section = section == key ? nil : key
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                header
                if let device = model.snapshot { overview(device) }
            }
            .background {
                LinearGradient(colors: [CiFiStyle.mist.opacity(0.78), CiFiStyle.paper],
                               startPoint: .top, endPoint: .bottom)
            }
            ScrollViewReader { reader in
                ScrollView(.vertical) {
                    content
                        .padding(.horizontal, PanelStyle.inset)
                        .padding(.bottom, 10)
                        .background(GeometryReader { geometry in
                            Color.clear
                                .onAppear { measuredHeight = ceil(geometry.size.height) }
                                .onChange(of: geometry.size.height) { _, height in measuredHeight = ceil(height) }
                        })
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: min(measuredHeight, 446))
                .task(id: section) {
                    guard let section else { return }
                    await Task.yield()
                    guard !Task.isCancelled else { return }
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                        reader.scrollTo(section, anchor: .top)
                    }
                }
            }
            PanelStyle.rule
            footer
        }
        .font(PanelStyle.detail)
        .frame(width: PanelStyle.width)
        .fixedSize(horizontal: true, vertical: true)
        .foregroundStyle(CiFiStyle.ink)
        .tint(CiFiStyle.accent)
        .background(CiFiStyle.paper.opacity(reduceTransparency || contrast == .increased ? 1 : 0.96))
        .onDisappear { if section == .clients { section = nil } }
        .onChange(of: model.address) { _, _ in section = nil; pending = nil }
        .onChange(of: model.isConnected) { _, connected in
            if !connected { section = nil; pending = nil }
        }
        .alert(pending?.title ?? "", isPresented: Binding(
            get: { pending != nil }, set: { if !$0 { pending = nil } }
        ), presenting: pending) { action in
            Button(L("取消", "Cancel"), role: .cancel) {}
            Button(action.title, role: .destructive) {
                guard let expected = pendingIdentity, expected == model.identity, model.isConnected, !model.busy,
                      model.capabilities.actions.contains(action) else { return }
                model.perform(action)
            }
        } message: { _ in
            Text(L("此操作可能暂时中断所有已连接设备的网络。确定继续吗？",
                   "This may briefly interrupt service for all connected devices. Continue?"))
        }
    }

    private var header: some View {
        HStack {
            DeviceHeading(device: model.snapshot, showIcon: true,
                          status: model.retryingRead ? model.statusText : (model.isConnected ? nil : L("未连接", "Disconnected")))
            if !model.isConnected && model.isRefreshing {
                ProgressView().controlSize(.small)
            }
        }
        .padding(.leading, PanelStyle.inset - 4)
        .padding(.trailing, PanelStyle.inset)
        .padding(.top, 13).padding(.bottom, 8)
    }

    @ViewBuilder private var content: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let device = model.snapshot, model.isConnected {
                liveMetrics(device)
                controls.padding(.bottom, 7)
                feedback
                let clientSummary = device.connectedCount.map { L("\($0) 台", "\($0)") } ?? ""
                disclosure(.clients, L("在线设备", "Connected devices"), icon: "laptopcomputer.and.iphone",
                           summary: clientSummary) {
                    clientDetails(device.clientReport)
                }
                let radios = device.radios.filter { radio in
                    RadioMetric.allCases.contains { $0.reading(radio)?.isFinite == true } ||
                        [radio.band, radio.pci, radio.cellID, radio.mode, radio.aggregation].contains { nonempty($0) != nil }
                }
                if !radios.isEmpty {
                    disclosure(.signal, L("信号详情", "Signal details"), icon: "antenna.radiowaves.left.and.right",
                               summary: radios.map { [$0.technology, $0.band].compactMap { $0 }.joined(separator: " ") }.joined(separator: " · ")) {
                        ForEach(radios.indices, id: \.self) { index in radioTable(radios[index]) }
                    }
                }
                if [model.address, device.wanIPv4, device.ipv6, device.dns, device.ssid, device.firmware].contains(where: { nonempty($0) != nil })
                    || device.uptime != nil || device.connectionTime != nil {
                    disclosure(.network, L("网络信息", "Network information"), icon: "network",
                               summary: PanelStyle.duration(device.uptime).map { L("运行 " + $0, "Up " + $0) } ?? "") {
                        VStack(spacing: 9) {
                            row(L("管理地址", "Management"), model.address)
                            row("WAN IP", device.wanIPv4)
                            row("IPv6", device.ipv6)
                            row("DNS", device.dns)
                            row("Wi-Fi", device.ssid)
                            row(L("运行时长", "Uptime"), PanelStyle.duration(device.uptime))
                            row(L("连接时长", "Connected for"), PanelStyle.duration(device.connectionTime))
                            row(L("固件版本", "Firmware"), device.firmware)
                        }
                        .padding(12).background(CiFiStyle.inset, in: RoundedRectangle(cornerRadius: CiFiStyle.fieldRadius))
                    }
                }
            } else {
                disconnected
                feedback
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var disconnected: some View {
        VStack(spacing: 10) {
            Image(systemName: model.needsLogin ? "lock.shield" : "antenna.radiowaves.left.and.right")
                .font(.system(size: 32, weight: .regular)).foregroundStyle(CiFiStyle.accent)
                .accessibilityHidden(true)
            Text(model.statusText).font(PanelStyle.detail).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            if let address = nonempty(model.address) {
                Text(address).font(PanelStyle.caption).foregroundStyle(CiFiStyle.secondary)
                    .textSelection(.enabled).multilineTextAlignment(.center)
            }
            Button(model.needsLogin ? L("登录设备", "Sign in") : L("连接设备", "Connect device")) {
                model.connectSettings()
            }.buttonStyle(.borderedProminent).controlSize(.regular).disabled(model.busy)
        }
        .padding(.vertical, 9).frame(maxWidth: .infinity)
    }

    private var footer: some View {
        HStack(spacing: 5) {
            iconButton("arrow.clockwise", L("刷新状态", "Refresh")) { model.refresh(manual: true) }
                .disabled(model.isRefreshing || model.busy)
            if model.isRefreshing && model.isConnected && model.lastUpdate == nil {
                Text(L("刷新中…", "Updating…")).font(PanelStyle.caption).foregroundStyle(CiFiStyle.secondary)
            } else if let date = model.lastUpdate, model.isConnected {
                Text(date, format: .dateTime.hour().minute().second()).monospacedDigit()
                    .font(PanelStyle.caption).foregroundStyle(CiFiStyle.secondary)
                    .accessibilityLabel(L("上次更新", "Last updated"))
                    .accessibilityValue(Text(date, format: .dateTime.hour().minute().second()))
            }
            Spacer(minLength: 0)
            if nonempty(model.address) != nil {
                iconButton("safari", L("打开管理后台", "Open admin page"), model.openAdmin)
            }
            PanelUpdateButton(updater: model.updater) {
                model.section = .general
                settings()
            }
            iconButton("gearshape", L("设置", "Settings"), settings)
            iconButton("power", L("退出 CiFi", "Quit CiFi"), quit)
        }
        .font(.system(size: 12, weight: .medium))
        .tint(CiFiStyle.secondary)
        .padding(.horizontal, PanelStyle.inset - 5)
        .padding(.vertical, 6)
        .background(CiFiStyle.canvas)
    }

    private func iconButton(_ icon: String, _ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 15, weight: .medium))
                .frame(width: 28, height: 28).contentShape(Circle())
        }
        .buttonStyle(PanelPressStyle()).help(title).accessibilityLabel(title)
    }

    private func nonempty(_ text: String?) -> String? {
        guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return text
    }

    @ViewBuilder private func overview(_ device: DeviceSnapshot) -> some View {
        let strength = device.radios.compactMap(\.rsrp).first(where: \.isFinite)
        let battery = device.battery.flatMap { (0...100).contains($0) ? $0 : nil }
        let temperature = device.temperature.flatMap { $0.isFinite ? $0 : nil }
        let bars = device.signalBars.flatMap { (0...4).contains($0) ? $0 : nil }
        if bars != nil || strength != nil || battery != nil || device.charging != nil || temperature != nil || device.connectedCount != nil {
            HStack(spacing: 6) {
                if let strength, let grade = RadioMetric.rsrp.grade(strength) {
                    Label(grade.title, systemImage: "antenna.radiowaves.left.and.right")
                        .foregroundStyle(grade == .poor ? CiFiStyle.orange : CiFiStyle.ink)
                        .help("RSRP  \(PanelStyle.decimal(strength)) dBm")
                } else if let bars {
                    Label("\(bars)/4", systemImage: "antenna.radiowaves.left.and.right")
                        .help(L("设备蜂窝信号", "Device cellular signal"))
                }
                if let battery {
                    Spacer(minLength: 0)
                    let charge = device.charging.map { $0 ? L("充电中", "Charging") : L("未充电", "Not charging") }
                    let description = [L("设备电量", "Device battery"), "\(battery)%", charge].compactMap { $0 }.joined(separator: " ")
                    HStack(spacing: 4) {
                        Image(nsImage: StatusImage.batteryIcon(battery, charging: device.charging))
                            .renderingMode(.template)
                            .foregroundStyle(device.charging == true ? PanelStyle.up : CiFiStyle.secondary)
                        Text("\(battery)%")
                    }
                    .accessibilityElement(children: .ignore).accessibilityLabel(description).help(description)
                } else if let charging = device.charging {
                    Spacer(minLength: 0)
                    Label(charging ? L("充电中", "Charging") : L("未充电", "Not charging"), systemImage: "bolt")
                }
                if let temperature {
                    Spacer(minLength: 0)
                    Label("\(PanelStyle.decimal(temperature))°C", systemImage: "thermometer.medium")
                        .help(L("设备温度", "Device temperature"))
                }
                if let count = device.connectedCount {
                    Spacer(minLength: 0)
                    Button { toggle(.clients) } label: {
                        Label(String(count), systemImage: "laptopcomputer.and.iphone")
                            .foregroundStyle(section == .clients ? CiFiStyle.accent : CiFiStyle.ink)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PanelPressStyle())
                    .accessibilityLabel(L("Wi-Fi 在线设备 \(count) 台", "\(count) connected Wi-Fi devices"))
                    .help(L("查看在线设备", "Show connected devices"))
                }
            }
            .font(PanelStyle.detail.monospacedDigit())
            .lineLimit(1).minimumScaleFactor(0.8)
            .labelStyle(ReadingLabel())
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .center)
            .overlay(alignment: .bottom) { PanelStyle.rule }
            .padding(.horizontal, PanelStyle.inset)
            .padding(.bottom, 4)
        }
    }

    @ViewBuilder private func clientDetails(_ report: ClientReport) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            switch report {
            case .notRequested:
                HStack {
                    ProgressView().controlSize(.small)
                    Text(L("正在读取设备列表…", "Loading devices…"))
                }
            case .unavailable:
                Label(L("暂时无法读取设备明细", "Device details unavailable"), systemImage: "info.circle")
            case .available(let list):
                if list.connected.isEmpty {
                    Text(L("当前没有设备连接 Wi-Fi", "No devices connected to Wi-Fi"))
                } else {
                    clientRows(list.connected)
                }
                if !list.otherLeases.isEmpty {
                    PanelStyle.rule
                    Text(L("其他 DHCP 租约 · 在线状态未知", "Other DHCP leases · Status unknown"))
                        .font(PanelStyle.caption.weight(.semibold))
                    clientRows(list.otherLeases)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .font(PanelStyle.caption)
        .foregroundStyle(CiFiStyle.secondary)
        .padding(11)
        .cifiSurface(radius: CiFiStyle.fieldRadius)
    }

    private func clientRows(_ clients: [NetworkClient]) -> some View {
        ForEach(clients) { client in
            if client.id != clients.first?.id { PanelStyle.rule }
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(verbatim: client.name ?? client.mac)
                        .lineLimit(1).truncationMode(.middle)
                        .foregroundStyle(CiFiStyle.ink).font(PanelStyle.detail)
                        .help(client.name ?? client.mac)
                    Spacer(minLength: 0)
                    if let ip = client.ip { Text(verbatim: ip).monospacedDigit().fixedSize() }
                }
                if client.name != nil {
                    Text(verbatim: client.mac).monospacedDigit()
                }
            }
            .textSelection(.enabled)
        }
    }

    @ViewBuilder private func liveMetrics(_ device: DeviceSnapshot) -> some View {
        let hasTraffic = device.sessionBytes != nil || device.todayBytes != nil || device.monthBytes != nil
        if model.rates.last != nil || hasTraffic {
            VStack(spacing: 14) {
                if let last = model.rates.last { speeds(last) }
                if hasTraffic {
                    traffic(device)
                        .padding(.vertical, 11)
                        .background(CiFiStyle.inset, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }
            .padding(.top, 12).padding(.bottom, 9)
        }
    }

    private func speeds(_ current: SpeedSample) -> some View {
        let unit = model.preferences.unit
        return VStack(spacing: 12) {
            HStack(spacing: 20) {
                rate(L("下载", "Download"), unit.format(current.down, rate: true), "arrow.down", PanelStyle.down)
                rate(L("上传", "Upload"), unit.format(current.up, rate: true), "arrow.up", PanelStyle.up)
            }
            if model.rates.count > 1 {
                SpeedGraph(samples: model.rates, unit: unit).frame(height: 103)
            }
        }
    }

    private func rate(_ title: String, _ value: String, _ symbol: String, _ color: Color) -> some View {
        let parts = value.split(maxSplits: 1, whereSeparator: \.isWhitespace)
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Image(systemName: symbol + ".circle.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(color)
                Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(CiFiStyle.secondary)
            }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(String(parts.first ?? "")).font(PanelStyle.number).tracking(-0.7)
                if parts.count > 1 {
                    Text(String(parts[1])).font(PanelStyle.caption).foregroundStyle(CiFiStyle.secondary)
                }
            }.lineLimit(1).minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func traffic(_ device: DeviceSnapshot) -> some View {
        let fields: [(String, UInt64?)] = [
            (L("本次连接", "Session"), device.sessionBytes),
            (L("今日", "Today"), device.todayBytes),
            (L("本月", "Month"), device.monthBytes)
        ]
        let values = fields.compactMap { title, bytes in bytes.map { (title, model.preferences.unit.format(Double($0))) } }
        if !values.isEmpty {
            HStack(spacing: 6) {
                ForEach(values.indices, id: \.self) { i in
                    if i > 0 { Rectangle().fill(CiFiStyle.line).frame(width: 1, height: 26) }
                    VStack(spacing: 3) {
                        Text(values[i].0).font(PanelStyle.caption).foregroundStyle(CiFiStyle.secondary)
                        Text(values[i].1).font(.system(size: 15, weight: .semibold, design: .rounded).monospacedDigit())
                            .lineLimit(1).minimumScaleFactor(0.75)
                    }
                    .accessibilityElement(children: .combine)
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }

    private func confirm(_ action: DeviceAction) {
        guard model.isConnected, !model.busy, model.capabilities.actions.contains(action) else { return }
        pendingIdentity = model.identity
        pending = action
    }

    private func actionLabel(_ title: String, _ symbol: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).accessibilityHidden(true)
            Text(title).lineLimit(1).minimumScaleFactor(0.84)
        }
        .frame(maxWidth: .infinity, minHeight: 32)
        .contentShape(Rectangle())
    }

    @ViewBuilder private var controls: some View {
        let actions = model.capabilities.actions
        let modes = actions.filter { [.auto, .prefer5G, .only4G, .only5G].contains($0) }
        let others = actions.filter { !modes.contains($0) }
        if !actions.isEmpty {
            HStack(spacing: 8) {
                if !modes.isEmpty {
                    Menu {
                        ForEach(modes, id: \.self) { mode in
                            Button(mode.title) { confirm(mode) }
                        }
                    } label: {
                        actionLabel(L("网络模式", "Network mode"), "antenna.radiowaves.left.and.right")
                    }
                    .menuStyle(.borderlessButton).menuIndicator(.visible)
                    .padding(.horizontal, 8)
                    .frame(maxWidth: .infinity, minHeight: 32)
                    .foregroundStyle(CiFiStyle.accent)
                    .background(CiFiStyle.selection, in: RoundedRectangle(cornerRadius: CiFiStyle.fieldRadius))
                }
                if others.count == 1, let action = others.first {
                    Button { confirm(action) } label: {
                        actionLabel(action.title, action == .restart ? "arrow.triangle.2.circlepath" : "slider.horizontal.3")
                    }
                    .buttonStyle(PanelPressStyle())
                    .background(CiFiStyle.surface, in: RoundedRectangle(cornerRadius: CiFiStyle.fieldRadius))
                    .overlay {
                        RoundedRectangle(cornerRadius: CiFiStyle.fieldRadius).strokeBorder(CiFiStyle.line)
                            .allowsHitTesting(false)
                    }
                } else if others.count > 1 {
                    Menu {
                        ForEach(others, id: \.self) { action in
                            Button(action.title) { confirm(action) }
                        }
                    } label: {
                        actionLabel(L("设备操作", "Controls"), "slider.horizontal.3")
                    }
                    .menuStyle(.borderlessButton).menuIndicator(.visible)
                    .padding(.horizontal, 8)
                    .frame(maxWidth: .infinity, minHeight: 32)
                    .background(CiFiStyle.surface, in: RoundedRectangle(cornerRadius: CiFiStyle.fieldRadius))
                }
            }
            .disabled(model.busy)
            .controlSize(.regular)
        }
    }

    @ViewBuilder private var feedback: some View {
        if model.busy || nonempty(model.actionMessage) != nil {
            HStack(spacing: 8) {
                if model.busy { ProgressView().controlSize(.small) }
                Text(nonempty(model.actionMessage) ?? L("正在操作…", "Working…"))
                    .font(PanelStyle.caption).foregroundStyle(CiFiStyle.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func disclosure<Details: View>(_ key: Section, _ title: String, icon: String, summary: String = "",
                                           @ViewBuilder details: () -> Details) -> some View {
        let expanded = key == section
        return VStack(spacing: 9) {
            Button {
                toggle(key)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: icon).font(.system(size: 14, weight:.medium))
                        .frame(width: 20).foregroundStyle(expanded ? CiFiStyle.accent : CiFiStyle.secondary)
                    Text(title)
                    Spacer(minLength: 3)
                    if !summary.isEmpty {
                        Text(summary).lineLimit(1).font(PanelStyle.caption.monospacedDigit()).foregroundStyle(CiFiStyle.muted)
                            .help(summary)
                    }
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                        .rotationEffect(.degrees(expanded ? 90 : 0)).foregroundStyle(CiFiStyle.muted)
                }
                .padding(.horizontal, 4)
                .frame(minHeight: 34).contentShape(Rectangle())
            }
            .buttonStyle(PanelPressStyle())
            .accessibilityValue(expanded ? L("已展开", "Expanded") : L("已收起", "Collapsed"))
            if expanded { details().transition(.opacity) }
        }
        .id(key)
    }

    @ViewBuilder private func row(_ label: String, _ value: String?) -> some View {
        if let value = nonempty(value) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(label).foregroundStyle(CiFiStyle.secondary).fixedSize()
                Spacer(minLength: 2)
                Text(value).monospacedDigit().multilineTextAlignment(.trailing)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            .font(PanelStyle.caption)
        }
    }

    private func radioTable(_ radio: RadioInfo) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(radio.technology).font(PanelStyle.detail)
            ForEach(RadioMetric.allCases, id: \.self) { metric in
                if let value = metric.reading(radio), let grade = metric.grade(value) {
                    HStack(spacing: 8) {
                        Text(metric.rawValue).foregroundStyle(CiFiStyle.secondary)
                        Spacer(minLength: 2)
                        Text("\(PanelStyle.decimal(value)) \(metric.unit)").monospacedDigit()
                        Text(grade.title)
                            .foregroundStyle(grade == .poor ? CiFiStyle.orange : CiFiStyle.secondary)
                            .frame(width: 67, alignment: .trailing)
                    }
                    .font(PanelStyle.caption)
                    .help(metric.hint)
                    .accessibilityElement(children: .combine)
                    .accessibilityHint(metric.hint)
                }
            }
            row(L("频段", "Band"), radio.band)
            row("PCI", radio.pci)
            row("Cell ID", radio.cellID)
            row(L("组网模式", "5G mode"), radio.mode)
            row(L("载波聚合", "Aggregation"), radio.aggregation)
        }
        .padding(10)
        .background(CiFiStyle.inset, in: RoundedRectangle(cornerRadius: CiFiStyle.fieldRadius))
    }
}

private struct ReadingLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon.font(.system(size: 13, weight: .medium)).foregroundStyle(CiFiStyle.secondary)
            configuration.title
        }
    }
}

private struct PanelPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var enabled
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(enabled ? CiFiStyle.ink : CiFiStyle.muted)
            .background {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(CiFiStyle.ink.opacity(enabled ? (configuration.isPressed ? 0.12 : hovered ? 0.06 : 0) : 0))
            }
            .onHover { hovered = $0 }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovered)
    }
}

// Keep background checks and network failures out of the menu bar.
private struct PanelUpdateButton: View {
    @ObservedObject var updater: UpdateManager
    let openSettings: () -> Void

    var body: some View {
        switch updater.state {
        case .downloading:
            progress(L("正在下载更新", "Downloading update"))
        case .verifying:
            progress(L("正在校验安装包", "Verifying update"))
        case .installing:
            progress(L("正在安装更新", "Installing update"))
        case .restored:
            button("exclamationmark.circle.fill", .orange,
                   L("已恢复上一版本，查看更新设置", "Previous version restored. Review update settings."), openSettings)
        case .available, .failed:
            if let release = updater.available {
                let version = updateVersionLabel(release.version)
                if updater.canInstall {
                    button("arrow.down.circle.fill", CiFiStyle.accent,
                           L("下载并安装 CiFi \(version)，完成后重启", "Download CiFi \(version), install, and relaunch")) {
                        updater.install()
                    }
                } else {
                    button("arrow.up.right.circle.fill", CiFiStyle.accent,
                           L("查看 CiFi \(version) 发布页", "View CiFi \(version) on GitHub")) {
                        updater.showRelease()
                    }
                }
            }
        case .idle, .checking, .current: EmptyView()
        }
    }

    private func progress(_ title: String) -> some View {
        ProgressView().controlSize(.small).frame(width: 28, height: 28)
            .help(title).accessibilityLabel(title)
    }

    private func button(_ symbol: String, _ color: Color, _ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 18, weight: .medium))
                .foregroundStyle(color)
                .frame(width: 28, height: 28).contentShape(Circle())
        }
        .buttonStyle(.borderless).help(title).accessibilityLabel(title)
        .accessibilityIdentifier("panel-update")
    }
}
