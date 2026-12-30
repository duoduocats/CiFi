import AppKit
import SwiftUI

/// Dynamic colors shared by the menu, popover and the six settings pages.
enum CiFiStyle {
    static let radius: CGFloat = 14
    static let fieldRadius: CGFloat = 9
    static let gap: CGFloat = 14
    static let canvas = adaptive(0xF6F7FA, 0x26272C)
    static let navigation = adaptive(0xF0F2F7, 0x202126)
    static let surface = adaptive(0xFFFFFF, 0x27292E)
    static let currentPage = adaptive(0xFFFFFF, 0x32425D)
    static let paper = adaptive(0xFFFFFF, 0x1B1C20)
    static let inset = adaptive(0xF2F4F8, 0x2B2D33)
    static let ink = adaptive(0x17191F, 0xF7F7F9)
    static let secondary = adaptive(0x505564, 0xC3C6CF)
    static let muted = adaptive(0x626879, 0xADB1BF)
    static let line = adaptive(0xE4E6EC, 0x373940)
    static let grid = adaptive(0xD6DAE4, 0x42444E)
    static let selection = adaptive(0xE9F0FF, 0x273552)
    static let accent = adaptive(0x2459E9, 0x87AEFF)
    static let cobalt = adaptive(0x184ADA, 0xA3C5FF)
    static let teal = adaptive(0x007C72, 0x55DCC3)
    static let positive = adaptive(0x118054, 0x52D79F)
    static let orange = adaptive(0xAA4A0A, 0xFFB875)
    static let shadow = adaptive(0x1B273F, 0x000000)
    static let mist = adaptive(0xE4EEFF, 0x212F4D)
    static let sky = adaptive(0x5B90FC, 0x5893FF)
    static let aqua = adaptive(0x28B6DD, 0x3DDBDC)

    private static func adaptive(_ day: Int, _ night: Int) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let rgb = appearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua ? day : night
            return NSColor(srgbRed: CGFloat(rgb >> 16) / 255,
                           green: CGFloat((rgb >> 8) & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        })
    }
}

private struct Surface: ViewModifier {
    let radius: CGFloat
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.displayScale) private var scale
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background(shape.fill(CiFiStyle.surface))
            .overlay {
                shape.strokeBorder(contrast == .increased ? CiFiStyle.muted : CiFiStyle.line,
                                   lineWidth: contrast == .increased ? 1 : 1 / scale)
                    .allowsHitTesting(false)
            }
    }
}

extension View {
    func cifiSurface(radius: CGFloat = CiFiStyle.radius) -> some View {
        modifier(Surface(radius: radius))
    }
}

/// Static signal lines. Their coordinates are purely decorative, separate from
/// the sampled speed plot. No timer, image asset or blur pass is required.
struct SignalLines: View {
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        Canvas { context, size in
            let w = size.width, h = size.height
            let tint = GraphicsContext.Shading.linearGradient(Gradient(colors: [
                CiFiStyle.sky.opacity(0), CiFiStyle.sky, CiFiStyle.accent, CiFiStyle.aqua
            ]), startPoint: .zero, endPoint: CGPoint(x:w,y:h * 0.2))
            for i in 0...13 {
                let t = CGFloat(i)/13
                var line = Path()
                line.move(to: .init(x: -0.02*w, y: h*(0.25+t*0.39)))
                line.addCurve(to: .init(x:w*1.02, y:h*(0.42+0.41*t)),
                              control1: .init(x:w*0.45, y:h*(1.7-0.84*t)),
                              control2: .init(x:w*0.60, y:h*(-1.05+1.30*t)))
                context.stroke(line, with: tint, lineWidth: 0.65)
            }
        }
        .opacity(solid || contrast == .increased ? 0.12 : 0.33)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct CiFiWordmark: View {
    let size: CGFloat
    var body: some View {
        (Text("Ci") + Text("Fi").foregroundColor(CiFiStyle.accent))
            .font(.system(size: size, weight: .bold, design: .rounded))
            .tracking(-size * 0.042).foregroundStyle(CiFiStyle.ink)
            .accessibilityLabel("CiFi")
    }
}

/// The four bars always map to the hotspot's reported cellular signal.
struct SignalBars: View {
    let level: Int
    var body: some View {
        HStack(alignment: .bottom, spacing: 3) {
            ForEach(0..<4, id: \.self) { i in
                Capsule(style: .continuous)
                    .fill(i < level
                          ? LinearGradient(colors: [CiFiStyle.sky, CiFiStyle.accent], startPoint:.top, endPoint:.bottom)
                          : LinearGradient(colors: [CiFiStyle.muted.opacity(0.22)], startPoint:.top, endPoint:.bottom))
                    .frame(width: 5, height: 7 + CGFloat(i) * 5)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("蜂窝信号 \(level) / 4", "Cellular signal \(level) of 4"))
    }
}

/// Compact identity shared by the settings window and the popover.
struct DeviceHeading: View {
    let device: DeviceSnapshot?
    var showIcon = false
    var fallbackTitle: String = "CiFi"
    var status: String? = nil
    var body: some View {
        let active = device?.online
        let state = status ?? (active == true ? L("在线", "Online") :
            active == false ? L("离线", "Offline") : L("已连接", "Connected"))
        let raw = device?.name ?? fallbackTitle
        let name = raw == "Photonicat 2 5G" && device?.network != nil ? "Photonicat 2" : raw
        let radio = device?.network
        let compact = radio.map(RadioLayout.canCombine) == true
        HStack(spacing: 10) {
            if showIcon {
                Image(nsImage: NSApp.applicationIconImage).resizable().interpolation(.high)
                    .frame(width: 44, height: 44).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(name).font(.system(size: showIcon ? 16 : 18, weight: .semibold))
                    .lineLimit(1).truncationMode(.middle).help(raw).accessibilityLabel(raw)
                HStack(spacing: 6) {
                    Circle()
                        .fill(device == nil ? CiFiStyle.muted : (active == false || status != nil) ? CiFiStyle.orange : CiFiStyle.positive)
                        .frame(width: 7, height: 7)
                    let details = [state,device?.carrier, compact ? nil : radio].compactMap { $0 }.joined(separator: " · ")
                    Text(details).foregroundStyle(CiFiStyle.secondary).lineLimit(device == nil ? 3 : 1).help(details)
                }
                .font(.system(size:12,weight:.medium))
            }
            SignalLines()
                .mask(LinearGradient(colors:[.clear,.black,.clear],startPoint:.leading,endPoint:.trailing))
                .frame(minWidth: 0, maxWidth: .infinity)
                .frame(height: 46)
                .layoutPriority(-1)
            let level = device?.signalBars.flatMap { (0...4).contains($0) ? $0 : nil }
            if compact, let radio, let level {
                let icon = StatusImage.radioIcon(radio, level: level)
                Image(nsImage: icon)
                    .renderingMode(.template)
                    .foregroundStyle(CiFiStyle.cobalt)
                    .fixedSize()
                    .accessibilityLabel(icon.accessibilityDescription ?? radio)
            } else if compact, let radio {
                // An unknown signal level is different from a measured zero.
                Text(radio).font(.system(size: 23, weight: .bold, design: .rounded))
                    .tracking(-0.6).foregroundStyle(CiFiStyle.cobalt).fixedSize()
            } else if let level {
                SignalBars(level: level).fixedSize()
            }
        }
        .foregroundStyle(CiFiStyle.ink)
    }
}
