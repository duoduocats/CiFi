import AppKit
import SwiftUI
import ServiceManagement

private enum SettingsMetrics {
    static let inset: CGFloat = 26
    static let sidebar: CGFloat = 158
    static let row: CGFloat = 42
    static let heading = Font.system(size: 21, weight: .semibold)
    static let title = Font.system(size: 13, weight: .regular)
    static let groupTitle = Font.system(size: 14, weight: .semibold)
    static let detail = Font.system(size: 12)
    static let number = Font.system(size: 13, weight: .medium).monospacedDigit()
}

private struct SettingsRule: View {
    var body: some View { Divider().overlay(CiFiStyle.line).accessibilityHidden(true) }
}

private struct SettingsGroup<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    init(_ title: String = "", @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !title.isEmpty {
                Text(title).font(SettingsMetrics.groupTitle).padding(.leading, 2).accessibilityAddTraits(.isHeader)
            }
            VStack(alignment: .leading, spacing: 0) { content() }
                .padding(.horizontal, 14).padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(CiFiStyle.canvas, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }
}

private struct PreferenceRow<Control: View>: View {
    let title: String
    let symbol: String
    let detail: String?
    let rowHeight: CGFloat
    let control: Control

    init(_ title: String, _ symbol: String, detail: String? = nil, rowHeight: CGFloat = SettingsMetrics.row,
         @ViewBuilder control: () -> Control) {
        self.title = title
        self.symbol = symbol
        self.detail = detail
        self.rowHeight = rowHeight
        self.control = control()
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 14, weight: .medium))
                .frame(width: 22).foregroundStyle(CiFiStyle.secondary).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(SettingsMetrics.title)
                if let detail, !detail.isEmpty {
                    Text(detail).font(SettingsMetrics.detail).foregroundStyle(CiFiStyle.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            control
        }
        .padding(.vertical, detail == nil ? 2 : 10)
        .frame(minHeight: rowHeight)
    }
}

private struct ConnectionBanner: View {
    @ObservedObject var model: AppModel
    var manage: (() -> Void)? = nil

    var body: some View {
        if let manage {
            Button(action: manage) { label }
                .buttonStyle(.plain)
                .help(L("管理设备", "Manage Device"))
                .accessibilityHint(L("管理设备", "Manage Device"))
        } else {
            label
        }
    }

    private var label: some View {
        HStack(spacing: 12) {
            DeviceHeading(device: model.snapshot,
                          fallbackTitle: model.deviceLabel ?? L("随身 Wi-Fi", "Mobile Wi-Fi"),
                          status: model.isConnected ? nil : model.statusText)
            if model.busy { ProgressView().controlSize(.small) }
            if manage != nil {
                Image(systemName: "chevron.right")
                    .font(.system(size: 12,weight:.semibold))
                    .foregroundStyle(CiFiStyle.secondary)
                    .frame(width: 25,height:25)
                    .background(CiFiStyle.paper.opacity(0.8), in: Circle())
                    .accessibilityLabel(L("管理设备", "Manage Device"))
            }
        }
        .padding(.horizontal, 17).padding(.vertical, 11)
        .background {
            LinearGradient(colors: [CiFiStyle.mist, CiFiStyle.selection.opacity(0.48)],
                           startPoint: .bottomLeading, endPoint: .topTrailing)
        }
        .clipShape(RoundedRectangle(cornerRadius: CiFiStyle.radius, style: .continuous))
        .contentShape(Rectangle())
    }
}

struct SettingsView: View {
    @ObservedObject var model: AppModel
    @State private var confirmingReset = false
    @State private var hoveredPage: SettingsSection?
    @FocusState private var focusedPage: SettingsSection?
    @Namespace private var sidebarMotion
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 7) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().interpolation(.high)
                        .frame(width: 42, height: 42).accessibilityHidden(true)
                    CiFiWordmark(size: 25)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 8).padding(.top, 22).padding(.bottom, 24)
                VStack(spacing: 4) {
                    ForEach(SettingsSection.allCases, id: \.self) { section in
                        if section == .about {
                            Spacer(minLength: 10)
                        }
                        let active = section == model.section
                        Button { model.section = section } label: {
                            HStack(spacing: 10) {
                                Image(systemName: section.symbol)
                                    .symbolVariant(active ? .fill : .none)
                                    .font(.system(size: 15, weight: active ? .semibold : .regular))
                                    .foregroundStyle(active ? CiFiStyle.accent : CiFiStyle.secondary)
                                    .frame(width: 22).accessibilityHidden(true)
                                Text(section.title)
                                    .font(.system(size: 14, weight: active ? .semibold : .regular))
                                    .foregroundStyle(active ? CiFiStyle.accent : CiFiStyle.ink)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 11)
                            .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .background {
                            if active {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(CiFiStyle.currentPage)
                                    .shadow(color: CiFiStyle.shadow.opacity(0.08), radius: 4, y: 1)
                                    .matchedGeometryEffect(id: "selection", in: sidebarMotion)
                                    .transition(.identity)
                            } else if hoveredPage == section {
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .fill(CiFiStyle.inset)
                            }
                        }
                        .focused($focusedPage, equals: section)
                        .accessibilityAddTraits(active ? .isSelected : [])
                        .onHover { hovering in
                            if hovering { hoveredPage = section }
                            else if hoveredPage == section { hoveredPage = nil }
                        }
                    }
                }
                .animation(reduceMotion ? nil : .smooth(duration: 0.22), value: model.section)
                .onMoveCommand { direction in
                    let sections = SettingsSection.allCases
                    guard let current = sections.firstIndex(of: focusedPage ?? model.section),
                          direction == .up || direction == .down else { return }
                    let next = current + (direction == .up ? -1 : 1)
                    if sections.indices.contains(next) {
                        focusedPage = sections[next]
                        model.section = sections[next]
                    }
                }
            }
            .padding(.horizontal, 10).padding(.bottom, 14)
            .frame(width: SettingsMetrics.sidebar)
            .background {
                LinearGradient(colors: [CiFiStyle.navigation,CiFiStyle.mist.opacity(0.90)],
                               startPoint: .top, endPoint: .bottom)
                SignalSignature()
                    .padding(.bottom, 58)
                    .frame(maxHeight: .infinity, alignment: .bottom)
            }.clipped()
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                if model.section != .about {
                    HStack {
                        Text(model.section.title).font(SettingsMetrics.heading)
                            .accessibilityAddTraits(.isHeader)
                        Spacer()
                        if model.section == .general {
                            Button {
                                confirmingReset = true
                            } label: {
                                Label(L("恢复默认设置…", "Restore Defaults…"), systemImage: "arrow.counterclockwise")
                            }
                            .buttonStyle(.borderless)
                            .foregroundStyle(CiFiStyle.secondary)
                            .font(SettingsMetrics.detail)
                        }
                    }
                    .padding(.horizontal, SettingsMetrics.inset).padding(.top, 18).padding(.bottom, 3)
                }
                if model.section == .about {
                    about
                } else if model.section == .menu {
                    MenuPreferences(model: model)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: CiFiStyle.gap) {
                            switch model.section {
                            case .general: general
                            case .menu: EmptyView()
                            case .device: DeviceLoginView(model: model)
                            case .refresh: refresh
                            case .notifications: NotificationPreferences(model: model)
                            case .about: EmptyView()
                            }
                        }
                        .toggleStyle(.switch)
                        .padding(.horizontal, SettingsMetrics.inset)
                        .padding(.top, 12).padding(.bottom, 14)
                    }
                    .id(model.section)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(CiFiStyle.paper)
        }
        .tint(CiFiStyle.accent)
        .foregroundStyle(CiFiStyle.ink)
        .frame(minWidth: 660, idealWidth: 760, minHeight: 480, idealHeight: 540)
        .alert(L("恢复默认设置？", "Restore default settings?"), isPresented: $confirmingReset) {
            Button(L("取消", "Cancel"), role: .cancel) {}
            Button(L("恢复默认设置", "Restore Defaults"), role: .destructive) { model.resetPreferences() }
        } message: {
            Text(L("将重置显示顺序、更新设置、刷新频率和提醒偏好。", "Display order, update settings, refresh intervals and alert preferences will be reset."))
        }
    }

    private var general: some View {
        Group {
            ConnectionBanner(model: model) { model.section = .device }
            SettingsGroup(L("应用偏好", "Preferences")) {
                let title = L("开机启动", "Open at login")
                PreferenceRow(title, "power", detail: L("登录 Mac 时在菜单栏启动 CiFi。", "Start CiFi in the menu bar when you sign in.")) {
                    Toggle(title, isOn: Binding(get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) })).labelsHidden()
                }
                if SMAppService.mainApp.status == .requiresApproval {
                    Button(L("在系统设置中允许登录项", "Allow in System Settings")) {
                        SMAppService.openSystemSettingsLoginItems()
                    }.buttonStyle(.link).padding(.bottom, 8)
                }
                SettingsRule()
                PreferenceRow(L("流量单位", "Traffic units"), "arrow.up.arrow.down") {
                    Picker(L("流量单位", "Traffic units"), selection: $model.preferences.unit) {
                        ForEach(TrafficUnit.allCases, id: \.self) { Text($0.title).tag($0) }
                    }.labelsHidden().frame(maxWidth: 174, alignment: .trailing)
                }
            }
            SoftwareUpdates(updater: model.updater)
        }
    }

    private var refresh: some View {
        Group {
            SettingsGroup(L("自动刷新", "Automatic refresh")) {
                interval(L("面板展开时", "Panel open"), value: $model.preferences.openInterval, range: 1...10, step: 1)
                SettingsRule()
                interval(L("面板关闭时", "Panel closed"), value: $model.preferences.closedInterval, range: 10...300, step: 5)
            }
            SettingsGroup {
                PreferenceRow(L("节能", "Energy saving"), "leaf",
                              detail: L("Mac 睡眠时暂停刷新。设备离线时自动延长重试间隔。",
                                        "Polling pauses during sleep. CiFi retries less often while the device is offline.")) {
                    EmptyView()
                }
            }
        }
    }

    private func interval(_ title: String, value: Binding<Double>,
                          range: ClosedRange<Double>, step: Double) -> some View {
        VStack(spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: range.lowerBound == 1 ? "menubar.rectangle" : "moon")
                    .font(.system(size: 14, weight: .medium)).frame(width: 22)
                    .foregroundStyle(CiFiStyle.accent).accessibilityHidden(true)
                Text(title).font(SettingsMetrics.title)
                Spacer()
                let number = Int(value.wrappedValue)
                Text(L("\(number) 秒", "\(number) s")).font(SettingsMetrics.number).foregroundStyle(CiFiStyle.accent)
                Stepper(title, value: value, in: range, step: step).labelsHidden()
            }
            Slider(value: value, in: range, step: step) { Text(title) }
                .labelsHidden().accessibilityValue(Text(L("\(Int(value.wrappedValue)) 秒", "\(Int(value.wrappedValue)) seconds")))
            HStack {
                Text(L("\(Int(range.lowerBound)) 秒","\(Int(range.lowerBound)) s"))
                Spacer()
                Text(L("\(Int(range.upperBound)) 秒","\(Int(range.upperBound)) s"))
            }.font(SettingsMetrics.detail.monospacedDigit()).foregroundStyle(CiFiStyle.muted)
        }.padding(.vertical, 18)
    }

    private var about: some View {
        VStack(spacing: 9) {
            Image(nsImage: NSApp.applicationIconImage).resizable().interpolation(.high)
                .frame(width: 102, height: 102).accessibilityHidden(true)
                .background {
                    SignalLines().frame(width: 436, height: 162)
                        .mask(LinearGradient(colors: [.clear, .black, .black, .clear],
                                             startPoint: .leading, endPoint: .trailing))
                }
            CiFiWordmark(size: 33)
            Text("See your signal.").font(.system(size: 16, weight: .medium, design: .rounded))
                .foregroundStyle(CiFiStyle.secondary)
            let version = updateVersionLabel(model.updater.currentVersion)
            let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
            Text(L("版本 \(version)", "Version \(version)") + (build.map { L("（\($0)）", " (\($0))") } ?? ""))
                .font(SettingsMetrics.detail).monospacedDigit().padding(.top, 18)
            Text(L("随身 Wi-Fi 管理工具", "Mobile Wi-Fi management"))
                .foregroundStyle(CiFiStyle.secondary).font(SettingsMetrics.detail)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}


func updateVersionLabel(_ version: String) -> String {
    version.replacingOccurrences(of: "-beta.", with: " Beta ")
}

private struct SoftwareUpdates: View {
    @ObservedObject var updater: UpdateManager

    var body: some View {
        SettingsGroup(L("软件更新", "Software Update")) {
            HStack(spacing: 10) {
                if updater.working {
                    ProgressView().controlSize(.small).frame(width: 22)
                        .accessibilityLabel(status)
                } else {
                    Image(systemName: warning ? "exclamationmark.triangle" : "arrow.down.app")
                        .font(.system(size: 16, weight: .medium)).frame(width: 22)
                        .foregroundStyle(warning ? CiFiStyle.orange : CiFiStyle.accent)
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("CiFi " + updateVersionLabel(updater.currentVersion))
                        .font(SettingsMetrics.number)
                    Text(status)
                        .font(SettingsMetrics.detail).foregroundStyle(CiFiStyle.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 0)
                action.fixedSize().disabled(updater.working)
                    .contextMenu {
                        if updater.available != nil {
                            Button(L("查看发布说明", "View Release Notes")) { updater.showRelease() }
                            Button(L("重新检查", "Check Again")) { updater.checkNow() }
                        }
                    }
            }
            .padding(.vertical, 10)
            SettingsRule()
            HStack(spacing: 12) {
                Toggle(isOn: $updater.automaticChecks) {
                    Text(L("自动检查更新", "Check automatically")).frame(maxWidth: .infinity, alignment: .leading)
                }
                    .accessibilityIdentifier("automatic-update-checks")
                    .help(L("在后台检查 GitHub 上的新版本。", "Check GitHub for new releases in the background."))
                Rectangle().fill(CiFiStyle.line).frame(width: 1, height: 20)
                Toggle(isOn: $updater.includeBeta) {
                    Text(L("接收 Beta 版", "Include betas")).frame(maxWidth: .infinity, alignment: .leading)
                }
                    .accessibilityIdentifier("beta-updates")
                    .help(L("同时检查正式版和 Beta 版。", "Check both stable and beta releases."))
            }
            .font(SettingsMetrics.title)
            .frame(minHeight: SettingsMetrics.row)
            .disabled(updater.working)
            SettingsRule()
            let silent = L("静默更新", "Silent updates")
            PreferenceRow(silent, "moon", detail: L("后台发现新版本时自动安装并重启 CiFi。", "Install updates in the background and restart CiFi.")) {
                Toggle(silent, isOn: $updater.silentInstall)
                    .labelsHidden()
                    .accessibilityIdentifier("silent-updates")
                    .disabled(!updater.automaticChecks || updater.working)
            }
        }
    }

    @ViewBuilder private var action: some View {
        if updater.available != nil {
            if updater.canInstall {
                Button(L("安装并重启", "Install & Relaunch")) { updater.install() }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("install-update")
            } else {
                Button(L("查看发布页", "View Release")) { updater.showRelease() }
                    .accessibilityIdentifier("open-release")
            }
        } else {
            Button(L("检查更新", "Check for Updates")) { updater.checkNow() }
                .accessibilityIdentifier("check-for-updates")
        }
    }

    private var warning: Bool {
        switch updater.state {
        case .failed, .restored: true
        default: false
        }
    }

    private var status: String {
        switch updater.state {
        case .idle:
            if let date = updater.lastChecked {
                let time = date.formatted(date: .abbreviated, time: .shortened)
                return L("上次检查 \(time)", "Last checked \(time)")
            }
            return L("尚未检查更新", "Not checked yet")
        case .checking: return L("正在检查更新…", "Checking for updates…")
        case .current: return L("已是最新版本", "CiFi is up to date")
        case .available:
            guard let release = updater.available else { return L("有新版本", "Update available") }
            let version = updateVersionLabel(release.version)
            return L("可更新至 \(version)", "\(version) available")
        case .downloading: return L("正在下载更新…", "Downloading update…")
        case .verifying: return L("正在校验安装包…", "Verifying update…")
        case .installing: return L("正在安装，即将重启 CiFi…", "Installing and relaunching CiFi…")
        case .failed(let message): return message
        case .restored(let failed):
            let version = updateVersionLabel(failed)
            return L("\(version) 启动失败，已恢复上一版本。", "\(version) failed to start. The previous version was restored.")
        }
    }
}

// A small desktop crop gives the 1:1 status image a realistic menu-bar context.
private struct MenuLandscape: View {
    @Environment(\.colorScheme) private var appearance
    var body: some View {
        Canvas { context, size in
            let w = size.width, h = size.height
            let sky = Gradient(colors: [CiFiStyle.sky, CiFiStyle.aqua.opacity(0.55)])
            context.fill(Path(CGRect(origin: .zero, size:size)),
                         with: .linearGradient(sky, startPoint:.zero, endPoint:.init(x:w, y:h)))
            for i in 0..<4 {
                let t = CGFloat(i)
                var path = Path()
                path.move(to: .init(x:0, y:h*(0.49+t*0.15)))
                path.addCurve(to: .init(x:w, y:h*(0.38+t*0.16)),
                              control1: .init(x:w*0.41, y:h*(1.65-t*0.37)),
                              control2: .init(x:w*0.59, y:h*(-0.38+t*0.49)))
                path.addLine(to:.init(x:w, y:h))
                path.addLine(to:.init(x:0, y:h))
                path.closeSubpath()
                let colors: [Color] = [.white.opacity(0.34), Color.blue.opacity(0.84),
                                       Color.indigo.opacity(0.72), Color.blue.opacity(0.8)]
                context.fill(path, with:.linearGradient(Gradient(colors: [colors[i],colors[(i+1)%4]]),
                                                         startPoint:.init(x:w*0.2,y:0), endPoint:.init(x:w*0.88,y:h)))
            }
        }
        .opacity(appearance == .dark ? 0.72 : 1)
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

// Keep hidden fields available below their neighbours; only active fields are persisted.
private struct MenuPreferences: View {
    @ObservedObject var model: AppModel
    @State private var order: [MenuField] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            let image = model.menuImage
            VStack(spacing: 9) {
                HStack(spacing: 8) {
                    Text(L("菜单栏预览", "Menu bar preview")).font(SettingsMetrics.groupTitle)
                    Text("\(Int(image.size.width)) pt")
                        .font(SettingsMetrics.detail.monospacedDigit()).foregroundStyle(CiFiStyle.muted)
                        .help(L("菜单栏图像宽度", "Status image width"))
                    Spacer(minLength: 6)
                    Picker(L("显示模式", "Display mode"), selection: $model.preferences.compact) {
                        Text(L("紧凑", "Compact")).tag(true)
                        Text(L("完整", "Full")).tag(false)
                    }.labelsHidden().pickerStyle(.segmented).fixedSize()
                }
                ViewThatFits(in: .horizontal) {
                    HStack {
                        Image(systemName: "apple.logo").font(.system(size: 14, weight: .medium))
                        Text("CiFi").font(.system(size: 13,weight: .semibold))
                        Spacer(minLength: 10)
                        status(image)
                    }
                    HStack { Spacer(minLength: 0); status(image) }
                    ScrollView(.horizontal) { status(image) }
                }
                .frame(maxWidth: .infinity, minHeight: 32)
                .padding(.horizontal, 12)
                .background(CiFiStyle.paper.opacity(0.81))
                .padding(.bottom, 36)
                .background { MenuLandscape() }
                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 11).strokeBorder(CiFiStyle.ink.opacity(0.08), lineWidth: 0.8) }
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(L("显示项目", "Shown items")).font(SettingsMetrics.groupTitle)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Label(L("拖动排序", "Drag to reorder"), systemImage: "arrow.up.arrow.down")
                        .font(SettingsMetrics.detail).foregroundStyle(CiFiStyle.muted)
                }
                GeometryReader { proxy in
                    let usable = (proxy.size.height - 14) / CGFloat(MenuField.allCases.count)
                    let rowHeight = min(44, max(33, floor(usable)))
                    List {
                        ForEach(order, id: \.self) { field in
                            HStack(spacing: 10) {
                                Image(systemName: "line.3.horizontal")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(CiFiStyle.muted)
                                    .frame(width: 16).accessibilityHidden(true)
                                Image(systemName: field.symbol)
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundStyle(model.preferences.fields.contains(field) ? CiFiStyle.accent : CiFiStyle.secondary)
                                    .frame(width: 22).accessibilityHidden(true)
                                Text(field.title).font(SettingsMetrics.title)
                                Spacer(minLength: 0)
                                Toggle(field.title, isOn: visibility(field)).labelsHidden()
                                    .disabled(model.preferences.fields == [field])
                            }
                            .frame(minHeight: rowHeight - 2)
                            .listRowInsets(EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 8))
                            .listRowBackground(Color.clear)
                            .listRowSeparatorTint(CiFiStyle.line)
                            .accessibilityAction(named: Text(L("上移", "Move up"))) { move(field, offset: -1) }
                            .accessibilityAction(named: Text(L("下移", "Move down"))) { move(field, offset: 1) }
                        }
                        .onMove(perform: reorder)
                    }
                    .listStyle(.plain).scrollContentBackground(.hidden)
                    .environment(\.defaultMinListRowHeight, rowHeight)
                    .padding(.vertical, 4)
                }
                .frame(maxHeight: CGFloat(MenuField.allCases.count) * 44 + 14)
                .background(CiFiStyle.canvas, in: RoundedRectangle(cornerRadius: 12))
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .toggleStyle(.switch)
        .padding(.horizontal, SettingsMetrics.inset)
        .padding(.top, 12).padding(.bottom, 18)
        .onAppear { syncOrder() }
        .onChange(of: model.preferences.fields) { _, _ in syncOrder() }
    }

    private func status(_ image: NSImage) -> some View {
        Image(nsImage: image)
            .renderingMode(.template)
            .fixedSize()
            .accessibilityLabel(image.accessibilityDescription ?? L("当前菜单栏内容", "Current menu bar items"))
    }

    private func syncOrder() {
        let visible = model.preferences.fields
        guard order.isEmpty || order.filter(visible.contains) != visible else { return }
        order = visible + MenuField.allCases.filter { !visible.contains($0) }
    }

    private func visibility(_ field: MenuField) -> Binding<Bool> {
        Binding(get: { model.preferences.fields.contains(field) }, set: { enabled in
            var active = Set(model.preferences.fields)
            if enabled { active.insert(field) } else { active.remove(field) }
            guard !active.isEmpty else { return }
            model.preferences.fields = order.filter(active.contains)
        })
    }

    private func move(_ field: MenuField, offset: Int) {
        guard let source = order.firstIndex(of: field), order.indices.contains(source + offset) else { return }
        reorder(from: IndexSet(integer: source), to: source + (offset > 0 ? 2 : -1))
    }

    private func reorder(from: IndexSet, to: Int) {
        order.move(fromOffsets: from, toOffset: to)
        let active = model.preferences.fields
        model.preferences.fields = order.filter(active.contains)
    }
}

private struct NotificationPreferences: View {
    @ObservedObject var model: AppModel

    var body: some View {
        SettingsGroup {
            PreferenceRow(L("系统通知", "System notifications"), "bell.badge", detail: model.notificationStatus) {
                Button(L("检查权限", "Check Access")) { model.requestNotifications() }
            }
        }
        SettingsGroup {
            ForEach(AlertKind.allCases, id: \.self) { kind in
                if kind != AlertKind.allCases.first { SettingsRule() }
                PreferenceRow(kind.title, kind.symbol, rowHeight: 39) {
                    threshold(for: kind)
                        .disabled(!model.preferences.enabledAlerts.contains(kind))
                        .foregroundStyle(model.preferences.enabledAlerts.contains(kind) ? .primary : .secondary)
                    Toggle(kind.title, isOn: alertBinding(kind)).labelsHidden()
                }
            }
        }
    }

    @ViewBuilder private func threshold(for kind: AlertKind) -> some View {
        let prefs = $model.preferences
        switch kind {
        case .lowBattery:
            Text("\(model.preferences.lowBattery)%").font(SettingsMetrics.number)
            Stepper(kind.title, value: prefs.lowBattery, in: 5...95, step: 5).labelsHidden()
        case .hot:
            Text("\(model.preferences.hotTemperature) °C").font(SettingsMetrics.number)
            Stepper(kind.title, value: prefs.hotTemperature, in: 30...90).labelsHidden()
        case .weakSignal:
            Text("\(model.preferences.weakRSRP) dBm").font(SettingsMetrics.number)
            Stepper(kind.title, value: prefs.weakRSRP, in: -130 ... -65).labelsHidden()
        case .traffic:
            Text("\(model.preferences.dailyGB.formatted(.number.precision(.fractionLength(0...1)))) GB")
                .font(SettingsMetrics.number)
            Stepper(kind.title, value: prefs.dailyGB, in: 0.1...1000,
                    step: model.preferences.dailyGB <= 1 ? 0.1 : 1).labelsHidden()
        default: EmptyView()
        }
    }

    private func alertBinding(_ kind: AlertKind) -> Binding<Bool> {
        Binding(get: { model.preferences.enabledAlerts.contains(kind) }, set: { enabled in
            if enabled {
                let needsPermission = model.preferences.enabledAlerts.isEmpty
                model.preferences.enabledAlerts.insert(kind)
                if needsPermission { model.requestNotifications() }
            } else {
                model.preferences.enabledAlerts.remove(kind)
            }
        })
    }
}


// Passwords live only in the secure field and are handed directly to the login service.
// An explicit confirmation is tied to both the tested address and the device identity.
struct DeviceLoginView: View {
    @ObservedObject var model: AppModel
    private struct Target: Equatable {
        let address: String
        let fingerprint: String?
    }
    @FocusState private var passwordFocused: Bool
    @State private var addressDraft: String?
    @State private var manualOverride: Bool?
    @State private var password = ""
    @State private var updatingPassword = false
    @State private var clearConfirmation = false
    @State private var confirmed: Target?
    @State private var save = false
    @State private var automatic = false

    private var target: Target { Target(address: model.address, fingerprint: model.fingerprint) }
    private func displayID(_ value: String) -> String {
        let hex = value.replacingOccurrences(of: ":", with: "")
        guard hex.count == 64 && hex.allSatisfy(\.isHexDigit) else { return value }
        let groups = stride(from: 0, to: 64, by: 8).map { String(hex.dropFirst($0).prefix(8)) }
        return groups.prefix(4).joined(separator: " ") + "\n" + groups.suffix(4).joined(separator: " ")
    }
    private var hasIdentity: Bool { !(target.fingerprint ?? "").isEmpty }
    private var trusted: Bool { confirmed == target }
    private var termsURL: URL? {
        guard let base = URL(string: model.address),
              let scheme = base.scheme?.lowercased(), ["http", "https"].contains(scheme),
              base.host != nil, base.user == nil, base.password == nil else { return nil }
        return base.appendingPathComponent("tos")
    }
    private var manual: Bool { manualOverride ?? !model.preferences.manualAddress.isEmpty }
    private var draft: String { addressDraft ?? model.preferences.manualAddress }
    private var proposedAddress: String { manual ? draft.trimmingCharacters(in: .whitespacesAndNewlines) : "" }
    private var changed: Bool {
        (manual && proposedAddress.isEmpty) || proposedAddress != model.preferences.manualAddress
    }
    private var canSubmit: Bool {
        !model.busy && !changed && model.canLogin && !password.isEmpty && trusted && termsURL != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: CiFiStyle.gap) {
            connection
            if let error = model.errorText, !error.isEmpty {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(SettingsMetrics.detail).foregroundStyle(CiFiStyle.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !changed && model.canLogin && (!model.isConnected || updatingPassword) {
                credentials
            }
            if model.hasPassword || model.isConnected {
                session
            }
        }
        .onAppear(perform: resetDraft)
        .onDisappear { password = ""; confirmed = nil }
        .onChange(of: target) { _, _ in resetDraft() }
        .onChange(of: model.preferences.manualAddress) { _, _ in
            manualOverride = nil
            addressDraft = nil
            resetDraft()
        }
        .onChange(of: model.isConnected) { _, connected in
            if connected { resetDraft() }
        }
        .alert(L("清除凭据？", "Clear credentials?"), isPresented: $clearConfirmation) {
            Button(L("取消", "Cancel"), role: .cancel) {}
            Button(L("清除", "Clear"), role: .destructive) {
                model.forgetPassword()
                resetDraft()
            }
        } message: {
            Text(L("移除钥匙串中保存的管理密码。下次连接时需重新输入。", "Remove the saved management password from Keychain. You’ll need to enter it again to sign in."))
        }
    }

    @ViewBuilder private var connection: some View {
        ConnectionBanner(model: model)
        SettingsGroup {
            HStack {
                Text(L("管理地址", "Management address")).font(SettingsMetrics.title)
                Spacer()
                Picker(L("管理地址", "Management address"), selection: Binding(
                    get: { manual },
                    set: { manualOverride = $0; resetDraft() }
                )) {
                    Text(L("自动识别", "Automatic")).tag(false)
                    Text(L("手动", "Manual")).tag(true)
                }
                .labelsHidden().pickerStyle(.segmented).fixedSize()
            }.frame(minHeight: SettingsMetrics.row)
            HStack(spacing: 10) {
                if manual {
                    TextField(L("设备管理地址", "Device address"), text: Binding(
                        get: { draft },
                        set: { addressDraft = $0; resetDraft() }
                    ))
                    .textFieldStyle(.roundedBorder)
                    .disableAutocorrection(true)
                    .onSubmit(test)
                } else if !model.address.isEmpty && !changed {
                    Text(model.address).font(.body.monospacedDigit()).textSelection(.enabled)
                        .lineLimit(1).truncationMode(.middle).help(model.address)
                } else {
                    Text(L("自动获取网关", "Detect gateway automatically"))
                        .foregroundStyle(CiFiStyle.secondary)
                }
                Spacer(minLength: 0)
                Button(L("测试连接", "Test Connection"), action: test)
                    .disabled(manual && proposedAddress.isEmpty)
            }.padding(.bottom, 12)
            SettingsRule()
            HStack {
                Label(L("管理后台", "Web Console"), systemImage: "safari")
                    .font(SettingsMetrics.title)
                Spacer()
                Button { model.openAdmin() } label: {
                    Label(L("在浏览器中打开", "Open in Browser"), systemImage: "arrow.up.right")
                }
                .disabled(changed || model.address.isEmpty)
                .help(L("在浏览器中管理设备或修改密码", "Manage the device or change the password in your browser"))
            }.frame(minHeight: SettingsMetrics.row)
        }
        .disabled(model.busy)
    }

    private var credentials: some View {
        SettingsGroup(updatingPassword ? L("更新保存的密码", "Update saved password") : L("登录设备", "Sign In")) {
            VStack(alignment: .leading, spacing: 12) {
                if let id = model.fingerprint, !id.isEmpty {
                    HStack(alignment: .firstTextBaseline) {
                        Text(termsURL?.scheme == "https" ? L("证书指纹", "Certificate") : L("设备标识", "Device ID")).font(SettingsMetrics.detail).foregroundStyle(CiFiStyle.secondary)
                        Text(displayID(id)).font(.system(size: 12, design: .monospaced)).help(id)
                            .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    }
                }
                if termsURL?.scheme?.lowercased() == "http" {
                    Label(L("此设备使用未加密的 HTTP。请仅在可信网络中登录。",
                            "This device uses unencrypted HTTP. Sign in only on a trusted network."),
                          systemImage: "exclamationmark.triangle").font(SettingsMetrics.detail)
                        .foregroundStyle(CiFiStyle.secondary).fixedSize(horizontal: false, vertical: true)
                }
                SecureField(L("管理密码", "Management password"), text: $password)
                    .textFieldStyle(.roundedBorder).controlSize(.large).focused($passwordFocused)
                    .onSubmit(submit)
                    .onAppear { passwordFocused = true }
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Toggle(L("已核对设备并同意设备服务条款", "I verified the device and accept its terms"),
                           isOn: Binding(get: { confirmed == target }, set: { confirmed = $0 ? target : nil }))
                        .toggleStyle(.checkbox)
                    if let url = termsURL {
                        Link(L("查看条款", "Read terms"), destination: url)
                            .fixedSize()
                    }
                }
                HStack(spacing: 14) {
                    if hasIdentity {
                        Toggle(L("记住密码", "Remember password"), isOn: $save)
                            .toggleStyle(.checkbox).disabled(!trusted)
                            .help(L("保存到 macOS 钥匙串", "Save to macOS Keychain"))
                        Toggle(L("自动登录", "Auto-login"), isOn: $automatic)
                            .toggleStyle(.checkbox).disabled(!trusted || !save)
                    } else {
                        Text(L("仅本次登录，不保存密码。", "Sign in once without saving the password."))
                            .font(SettingsMetrics.detail).foregroundStyle(CiFiStyle.secondary)
                    }
                    Spacer(minLength: 0)
                    if updatingPassword {
                        Button(L("取消", "Cancel"), action: resetDraft)
                    }
                    Button(L("登录", "Sign In"), action: submit)
                        .buttonStyle(.borderedProminent)
                        .disabled(!canSubmit)
                }
            }.padding(.vertical, 10)
        }.disabled(model.busy)
    }

    private var session: some View {
        SettingsGroup(L("登录与安全", "Sign-in & security")) {
            if model.hasPassword {
                let title = L("自动登录", "Auto-login")
                PreferenceRow(title, "key", detail: L("仅限已确认的设备", "Trusted device only")) {
                    Toggle(title, isOn: Binding(get: { model.preferences.autoLogin }, set: model.setAutoLogin)).labelsHidden()
                        .disabled(changed || !model.isTrusted || !hasIdentity)
                }
                SettingsRule()
            }
            HStack(spacing: 10) {
                if model.isConnected && !model.hasPassword {
                    Label(L("本次登录", "Current session"), systemImage: "person.crop.circle")
                }
                if model.hasPassword {
                    Button(L("清除凭据…", "Clear Credentials…"), role: .destructive) { clearConfirmation = true }
                }
                Spacer(minLength: 0)
                if model.isConnected && model.canLogin && !changed && !updatingPassword {
                    Button(model.hasPassword ? L("更新保存的密码", "Update Saved Password") : L("保存密码", "Save Password")) {
                        resetDraft()
                        save = true
                        updatingPassword = true
                    }
                }
                if model.isConnected {
                    Button(L("退出登录", "Sign Out")) {
                        resetDraft()
                        model.logout()
                    }
                }
            }.frame(minHeight: SettingsMetrics.row)
        }.disabled(model.busy)
    }

    private func resetDraft() {
        password = ""
        confirmed = nil
        updatingPassword = false
        save = model.hasPassword && model.isTrusted
        automatic = save && model.preferences.autoLogin
    }
    private func test() {
        guard !model.busy, !manual || !proposedAddress.isEmpty else { return }
        resetDraft()
        model.testConnection(proposedAddress)
    }
    private func submit() {
        guard canSubmit else { return }
        let remember = hasIdentity && save
        if model.login(password: password, trust: trusted, remember: remember, automatic: automatic) {
            password = ""
        }
    }
}
