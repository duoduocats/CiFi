import AppKit
import CoreText

/// All dimensions are points in an 18 pt template. Two backing scales keep
/// rounded strokes sharp when the status item moves between displays.
@MainActor enum StatusImage {
    private static let height: CGFloat = 18
    private static var cache: (parts: [Part], compact: Bool, image: NSImage)?

    private enum Part: Equatable {
        case bars(Int), network(String), battery(Int, Bool?)
        case upload(String), download(String), temperature(String), today(String)

        func width(compact: Bool) -> CGFloat {
            switch self {
            case .bars: return 15
            case .network(let name): return name.count <= 3 ? (compact ? 19 : 20) : (compact ? 34 : 48)
            case .battery: return compact ? 49 : 57
            case .upload, .download: return compact ? 59 : 74
            case .temperature: return compact ? 32 : 41
            case .today: return compact ? 54 : 66
            }
        }

        var description: String {
            switch self {
            case .bars(let level): return L("蜂窝信号 \(level) / 4", "Cellular signal \(level) of 4")
            case .network(let name): return name
            case .battery(let value, let charging):
                let power = charging == true ? L("，充电中", ", charging") : ""
                return L("设备电量 \(value)%", "Device battery \(value)%") + power
            case .upload(let text): return L("上传 \(text)", "Upload \(text)")
            case .download(let text): return L("下载 \(text)", "Download \(text)")
            case .temperature(let text): return L("设备温度 \(text)", "Device temperature \(text)")
            case .today(let text): return L("今日流量 \(text)", "Data today \(text)")
            }
        }
    }

    static func draw(_ snapshot: DeviceSnapshot?, speed: SpeedSample?, preferences: Preferences) -> NSImage {
        let compact = preferences.compact
        let parts: [Part] = preferences.fields.compactMap { field in
            guard let device = snapshot else { return nil }
            switch field {
            case .signal:
                guard let bars = device.signalBars, (0...4).contains(bars) else { return nil }
                return .bars(bars)
            case .network:
                guard let name = device.network?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !name.isEmpty else { return nil }
                // A compact item only needs the radio family when the device
                // reports both the family and a deployment mode.
                if compact, let family = name.split(whereSeparator: { $0.isWhitespace }).first,
                   ["5G", "4G", "LTE", "NR"].contains(family.uppercased()) {
                    return .network(family.uppercased())
                }
                return .network(name)
            case .battery:
                guard let value = device.battery, (0...100).contains(value) else { return nil }
                return .battery(value, device.charging)
            case .upload, .download:
                guard let speed else { return nil }
                let value = field == .upload ? speed.up : speed.down
                guard value.isFinite, value >= 0 else { return nil }
                let label = preferences.unit.format(value, rate: true)
                return field == .upload ? .upload(label) : .download(label)
            case .temperature:
                guard let value = device.temperature, value.isFinite else { return nil }
                return .temperature(value.rounded().formatted(.number.precision(.fractionLength(0))) + "°C")
            case .today:
                guard let value = device.todayBytes else { return nil }
                return .today(preferences.unit.format(Double(value)))
            }
        }

        if let cache, cache.compact == compact && cache.parts == parts { return cache.image }
        let gap: CGFloat = compact ? 3 : 5
        let width: CGFloat = parts.isEmpty ? 18 :
            parts.reduce(2) { $0 + $1.width(compact: compact) } + CGFloat(parts.count - 1) * gap
        let size = NSSize(width: width, height: height)
        let image = NSImage(size: size)
        for scale: CGFloat in [1, 2] {
            guard let c = CGContext(data: nil, width: Int(width * scale), height: Int(height * scale),
                                    bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { continue }
            c.scaleBy(x: scale, y: scale)
            c.setFillColor(CGColor(gray: 0, alpha: 1))
            c.setStrokeColor(CGColor(gray: 0, alpha: 1))
            c.setLineJoin(.round)
            c.setLineCap(.round)
            if parts.isEmpty { brand(in: c) }
            c.translateBy(x: 1, y: 0)
            for part in parts {
                let span = part.width(compact: compact)
                c.saveGState()
                draw(part, width: span, compact: compact, scale: scale, in: c)
                c.restoreGState()
                c.translateBy(x: span + gap, y: 0)
            }
            guard let pixels = c.makeImage() else { continue }
            let rep = NSBitmapImageRep(cgImage: pixels)
            rep.size = size
            image.addRepresentation(rep)
        }
        image.isTemplate = true
        image.accessibilityDescription = parts.isEmpty ? "CiFi" : parts.map(\.description).joined(separator: ", ")
        cache = (parts, compact, image)
        return image
    }

    private static func draw(_ part: Part, width: CGFloat, compact: Bool, scale: CGFloat, in c: CGContext) {
        func label(_ text: String, after left: CGFloat = 0, bold: Bool = false) {
            let display = compact ? text.replacingOccurrences(of: " ", with: "") : text
            let font = NSFont.monospacedDigitSystemFont(ofSize: compact ? 11.5 : 12.5,
                                                       weight: bold ? .semibold : .medium)
            let value = NSAttributedString(string: display, attributes: [.font: font, .foregroundColor: NSColor.black])
            let line = CTLineCreateWithAttributedString(value)
            let box = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
            guard box.width > 0, box.height > 0 else { return }
            let factor = min(1, (width - left) / box.width)
            let x = left + (width - left - box.width * factor) / 2
            let y = (height - font.capHeight) / 2
            c.translateBy(x: (x * scale).rounded() / scale, y: (y * scale).rounded() / scale)
            c.scaleBy(x: factor, y: 1)
            c.textMatrix = .identity
            c.textPosition = .init(x: -box.minX, y: 0)
            CTLineDraw(line, c)
        }

        switch part {
        case .bars(let level):
            for i in 0..<4 {
                let rect = CGRect(x: 4 * i, y: 3, width: 3, height: (i + 1) * 3)
                c.setAlpha(i < level ? 1 : 0.32)
                c.addPath(CGPath(roundedRect: rect, cornerWidth: 1, cornerHeight: 1, transform: nil))
                c.fillPath()
            }
        case .network(let name):
            label(name, bold: true)
        case .battery(let value, let charging):
            let length: CGFloat = compact ? 17 : 20
            battery(value, charging: charging == true, width: length, in: c)
            label("\(value)%", after: length + 5)
        case .temperature(let text):
            label(compact ? text.replacingOccurrences(of: "°C", with: "°") : text)
        case .today(let text):
            c.setLineWidth(1.35)
            c.addPath(CGPath(roundedRect: CGRect(x: 0.8, y: 3.8, width: 10, height: 10),
                             cornerWidth: 2, cornerHeight: 2, transform: nil))
            c.move(to: .init(x: 1, y: 10.4)); c.addLine(to: .init(x: 10.5, y: 10.4))
            for x: CGFloat in [3.5, 8] {
                c.move(to: .init(x: x, y: 12.7)); c.addLine(to: .init(x: x, y: 15))
            }
            c.strokePath()
            label(text, after: 15)
        case .upload(let text), .download(let text):
            let up = part == .upload(text)
            let top: CGFloat = up ? 14 : 4
            let shoulder: CGFloat = up ? 10.5 : 7.5
            c.setLineWidth(1.55)
            c.move(to: .init(x: 4.5, y: height - top)); c.addLine(to: .init(x: 4.5, y: top))
            c.move(to: .init(x: 1, y: shoulder)); c.addLine(to: .init(x: 4.5, y: top))
            c.addLine(to: .init(x: 8, y: shoulder))
            c.strokePath()
            label(text, after: 12)
        }
    }

    private static func battery(_ value: Int, charging: Bool, width: CGFloat, in c: CGContext) {
        c.setLineWidth(1)
        c.setAlpha(0.74)
        c.addPath(CGPath(roundedRect: CGRect(x: 0.5, y: 3.5, width: width - 1, height: 11),
                         cornerWidth: 2.8, cornerHeight: 2.8, transform: nil))
        c.strokePath()
        c.move(to: CGPoint(x: width + 1, y: 7))
        c.addCurve(to: CGPoint(x: width + 1, y: 11),
                   control1: CGPoint(x: width + 3.2, y: 7.5), control2: CGPoint(x: width + 3.2, y: 10.5))
        c.fillPath()
        c.setAlpha(1)
        if value > 0 {
            let fill = max(1, (width - 4) * CGFloat(value) / 100)
            let radius = min(1.2, fill / 2)
            c.addPath(CGPath(roundedRect: CGRect(x: 2, y: 5, width: fill, height: 8),
                             cornerWidth: radius, cornerHeight: radius, transform: nil))
            c.fillPath()
        }
        if charging {
            // Clear a narrow halo so the bolt also reads against a full battery.
            let bolt = CGMutablePath()
            let x = width / 2
            bolt.addLines(between: [CGPoint(x:x + 2, y:16), CGPoint(x:x - 4, y:8.4),
                                    CGPoint(x:x, y:8.4), CGPoint(x:x - 2, y:2),
                                    CGPoint(x:x + 4, y:10.2), CGPoint(x:x, y:10.2)])
            bolt.closeSubpath()
            c.saveGState()
            c.setBlendMode(.clear)
            c.setLineWidth(2)
            c.addPath(bolt)
            c.strokePath()
            c.restoreGState()
            c.addPath(bolt)
            c.fillPath()
        }
    }

    // A fixed monochrome mark distinguishes the lack of a device reading
    // from an actual zero-bar cellular measurement.
    private static func brand(in c: CGContext) {
        let outline = CGMutablePath()
        outline.move(to: CGPoint(x: 1, y: 7))
        outline.addLine(to: CGPoint(x: 1, y: 15.2))
        outline.addQuadCurve(to: CGPoint(x: 3, y: 16), control: CGPoint(x: 1, y: 17.5))
        outline.addLine(to: CGPoint(x: 6.4, y: 13.4))
        outline.addQuadCurve(to: CGPoint(x: 11.6, y: 13.4), control: CGPoint(x: 9, y: 14.3))
        outline.addLine(to: CGPoint(x: 15, y: 16))
        outline.addQuadCurve(to: CGPoint(x: 17, y: 15.2), control: CGPoint(x: 17, y: 17.5))
        outline.addLine(to: CGPoint(x: 17, y: 7))
        outline.addCurve(to: CGPoint(x: 1, y: 7), control1: CGPoint(x: 17, y: 0), control2: CGPoint(x: 1, y: 0))
        outline.closeSubpath()
        c.addPath(outline)
        c.fillPath()
        c.setBlendMode(.clear)
        for i in 0..<4 {
            let h = 2.6 + 1.25 * CGFloat(i)
            c.addPath(CGPath(roundedRect: CGRect(x: 3.5 + 3 * CGFloat(i), y: 5, width: 2, height: h),
                             cornerWidth: 1, cornerHeight: 1, transform: nil))
            c.fillPath()
        }
    }
}
