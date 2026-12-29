import SwiftUI
import AppKit

/// Dynamic AppKit colors resolve the same way in the status popover and in settings.
enum CiFiStyle {
    static let radius: CGFloat = 14
    static let fieldRadius: CGFloat = 9
    static let gap: CGFloat = 12

    static let canvas = adaptive(0xF3F6FA, 0x141921)
    static let navigation = adaptive(0xF9FBFD, 0x191F29)
    static let surface = adaptive(0xFFFFFF, 0x202731)
    static let inset = adaptive(0xF0F4F9, 0x293240)
    static let ink = adaptive(0x152336, 0xF5F8FD)
    static let secondary = adaptive(0x475B71, 0xBECDDE)
    static let muted = adaptive(0x596E85, 0xA1B4C8)
    static let line = adaptive(0xDDE5EF, 0x343F50)
    static let grid = adaptive(0xD7E3EF, 0x38495B)
    static let selection = adaptive(0xDDEBFF, 0x223E63)
    static let accent = adaptive(0x105BD3, 0x82BAFF)
    static let teal = adaptive(0x00796D, 0x53DECA)
    static let orange = adaptive(0xAE4D0A, 0xFFB477)
    static let shadow = adaptive(0x254568, 0x000000)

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
    @Environment(\.colorScheme) var scheme
    @Environment(\.colorSchemeContrast) var contrast

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background {
                shape.fill(CiFiStyle.surface)
                    .shadow(color: CiFiStyle.shadow.opacity(scheme == .dark ? 0.14 : 0.045), radius: 5, y: 2)
            }
            .overlay {
                shape.strokeBorder(contrast == .increased ? CiFiStyle.muted : CiFiStyle.line, lineWidth: 1)
                    .allowsHitTesting(false)
            }
    }
}

extension View {
    func cifiSurface(radius: CGFloat = CiFiStyle.radius) -> some View {
        modifier(Surface(radius: radius))
    }
}

/// The panel uses the same geometry and type hierarchy as the status item.
struct CiFiRadioGlyph: View {
    let level: Int
    let network: String
    let size: CGFloat

    var body: some View {
        HStack(alignment: .bottom, spacing: size * 0.125) {
            ForEach(0..<4, id: \.self) { index in
                RoundedRectangle(cornerRadius: size * 0.081, style: .continuous)
                    .frame(width: size / 4, height: size * RadioLayout.height(index) / 16)
                    .opacity(index < level ? 1 : 0.26)
            }
        }
        .frame(width: size * 1.375, height: size, alignment: .bottom)
        .overlay(alignment: .topLeading) {
            Text(network).font(.system(size: size * 0.68, weight: .bold))
                .lineLimit(1).minimumScaleFactor(0.72)
                .frame(width: size * 0.98, height: size * 0.51)
                .fixedSize(horizontal: false, vertical: false)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("\(network)，蜂窝信号 \(level) / 4", "\(network), cellular signal \(level) of 4"))
    }
}
