import AppKit
import SwiftUI

// This executable is never linked into CiFi.app. It only receives sandboxed
// preview models and displays no onscreen windows.
@main
struct Preview {
    private enum CaptureError: Error {
        case missingIcon, layout(String), image(String), wrongLanguage
    }

    private static func fixture() -> DeviceSnapshot {
        var snapshot = DeviceSnapshot()
        snapshot.name = L("光影猫二代", "Photonicat 2")
        snapshot.online = true
        snapshot.carrier = L("示例运营商", "Sample Carrier")
        snapshot.network = "5G"
        snapshot.signalBars = 4
        snapshot.battery = 69
        snapshot.charging = true
        snapshot.temperature = 38.5
        snapshot.clients = 3
        snapshot.clientReport = .available(ClientList(connected: [
            NetworkClient(mac: "02:00:00:00:00:01", name: "Studio Mac", ip: "192.0.2.10"),
            NetworkClient(mac: "02:00:00:00:00:02", name: L("客厅平板", "Living Room Tablet"), ip: "192.0.2.11"),
            NetworkClient(mac: "02:00:00:00:00:03", name: nil, ip: nil)
        ], otherLeases: [
            NetworkClient(mac: "02:00:00:00:00:04", name: "Ethernet", ip: "192.0.2.12")
        ]))
        snapshot.sessionBytes = 683_300_000
        snapshot.todayBytes = 2_361_600_000
        snapshot.monthBytes = 18_563_000_000
        snapshot.radios = [
            RadioInfo(technology: "NR", rsrp: -81, rsrq: -10, sinr: 22, rssi: -61,
                      band: "n78", pci: "162", cellID: "12345", mode: "NSA"),
            RadioInfo(technology: "LTE", rsrp: -92, rsrq: -12, sinr: 13, rssi: -68,
                      band: "B3", pci: "141", cellID: "54321", aggregation: "B3 + B1")
        ]
        snapshot.wanIPv4 = "192.0.2.42"
        snapshot.ipv6 = "2001:db8::7"
        snapshot.dns = "192.0.2.53"
        snapshot.ssid = "CiFi Sample"
        snapshot.firmware = "Demo"
        snapshot.uptime = 28_975
        snapshot.connectionTime = 5_964
        return snapshot
    }

    private static func samples() -> [SpeedSample] {
        let now = Date()
        return (0...60).map { i in
            let t = Double(i)
            let burst: Double = (25...36).contains(i) ? 2.5 : 0
            let down = 3.6 + 1.4 * sin(t / 4.8) + 0.6 * cos(t / 1.4) + burst
            let up = 0.9 + 0.32 * cos(t / 5.7) + 0.2 * sin(t / 1.2)
            return SpeedSample(date: now.addingTimeInterval(t - 60), down: down * 1_000_000, up: up * 1_000_000)
        }
    }

    @MainActor static func main() {
        do { try produce() } catch {
            fputs("Preview failed: \(error)\n", stderr)
            exit(1)
        }
    }

    @MainActor private static func produce() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        guard let icon = NSImage(contentsOfFile: "Resources/CiFi.icns") else { throw CaptureError.missingIcon }
        app.applicationIconImage = icon
        let output = URL(fileURLWithPath: ".build/qa/preview", isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let language = Language.chinese ? "zh" : "en"
        guard CommandLine.arguments.contains("--expect-" + language) else { throw CaptureError.wrongLanguage }

        for dark in [false, true] {
            let suffix = language + "-" + (dark ? "dark" : "light")
            let rates = samples()
            var full = fixture()
            full.down = rates.last?.down
            full.up = rates.last?.up
            let model = AppModel(preview: full)
            model.rates = rates
            let partial = AppModel(preview: DeviceSnapshot())

            for (name, source) in [("full", model), ("partial", partial)] {
                try capture(DevicePanel(model: source, settings: {}, quit: {}),
                            output: output, name: "panel-\(name)-\(suffix)",
                            dark: dark, width: 350, fixedHeight: nil, scale: 2)
            }
            try capture(DevicePanel(model: model, settings: {}, quit: {}, showClients: true),
                        output: output, name: "panel-clients-\(suffix)",
                        dark: dark, width: 350, fixedHeight: nil, scale: 2)
            for section in SettingsSection.allCases {
                model.section = section
                for small in [false, true] {
                    let size = small ? "660x480" : "760x540"
                    try capture(SettingsView(model: model), output: output,
                                name: "settings-\(section.rawValue)-\(size)-\(suffix)",
                                dark: dark, width: small ? 660 : 760,
                                fixedHeight: small ? 480 : 540, scale: small ? 1 : 2)
                }
            }
        }
    }

    @MainActor private static func capture<Content: View>(
        _ content: Content, output: URL, name: String, dark: Bool,
        width: CGFloat, fixedHeight: CGFloat?, scale: CGFloat
    ) throws {
        let markerHeight: CGFloat = 26
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let scene = VStack(spacing: 0) {
            HStack {
                Text("CiFi").fontWeight(.semibold)
                Spacer()
                Text(L("模拟数据", "Sample data"))
            }
            .font(.system(size: 12)).foregroundStyle(.secondary)
            .padding(.horizontal, 14).frame(width: width, height: markerHeight)
            .background(Color.primary.opacity(0.055))
            content.frame(width: width, height: fixedHeight)
        }
        .frame(width: width)
        .background(Color(nsColor: .windowBackgroundColor))
        .environment(\.colorScheme, dark ? .dark : .light)

        let controller = NSHostingController(rootView: scene)
        controller.sizingOptions = []
        let host = controller.view
        host.appearance = appearance
        let initial = CGSize(width: width, height: (fixedHeight ?? 580) + markerHeight)
        host.frame = CGRect(origin: .zero, size: initial)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = appearance
        window.contentViewController = controller
        window.setContentSize(initial)
        defer { window.close() }

        // Allow GeometryReader to report the real scroll-content height and
        // let the hosting view adopt it before producing the bitmap.
        var stable = 0
        for _ in 0..<22 {
            RunLoop.current.run(until: Date().addingTimeInterval(0.04))
            host.layoutSubtreeIfNeeded()
            let target = fixedHeight.map { $0 + markerHeight } ?? ceil(controller.sizeThatFits(in: CGSize(width: width, height: 1200)).height)
            guard target.isFinite, target > markerHeight, target < 1200 else { throw CaptureError.layout("\(name) target \(target) pt") }
            if abs(host.bounds.height - target) > 0.5 {
                stable = 0
                window.setContentSize(CGSize(width: width, height: target))
            } else {
                stable += 1
                if stable >= 4 { break }
            }
        }
        let rect = host.bounds
        guard stable >= 4, abs(rect.width - width) < 0.5 else { throw CaptureError.layout("\(name) bounds \(rect), stable passes \(stable)") }
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(width * scale),
                                        pixelsHigh: Int(ceil(rect.height) * scale), bitsPerSample: 8,
                                        samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { throw CaptureError.image(name) }
        rep.size = rect.size
        host.cacheDisplay(in: rect, to: rep)
        guard let data = rep.representation(using: .png, properties: [:]) else { throw CaptureError.image(name) }
        try data.write(to: output.appendingPathComponent(name + ".png"), options: .atomic)
        print("\(name)  \(Int(width))×\(Int(rect.height - markerHeight)) pt  @\(Int(scale))x")
    }
}
