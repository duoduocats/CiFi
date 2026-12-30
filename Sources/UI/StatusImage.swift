import AppKit
import CoreText

/// Coordinates are in points from the bottom-left of the 18 pt menu template.
/// The network label and the four signal ticks share one 20 pt slot.
enum RadioLayout {
    static let width: CGFloat = 20
    static func canCombine(_ name: String) -> Bool {
        ["2G", "3G", "4G", "5G", "NR"].contains(name.uppercased())
    }
}

@MainActor enum StatusImage {
    private static let height: CGFloat = 18
    private static var cache: (parts: [Part], compact: Bool, image: NSImage)?
    private static var radioCache: (name: String, level: Int, image: NSImage)?
    private static var batteryCache: (level: Int, charging: Bool, image: NSImage)?

    private enum Part: Equatable {
        case bars(Int), network(String), radio(String, Int), battery(Int, Bool?)
        case upload(String), download(String), duplex(String, String, upFirst: Bool)
        case temperature(String), today(String)

        func width(compact: Bool) -> CGFloat {
            switch self {
            case .bars: return 15
            case .network(let name): return name.count <= 3 ? (compact ? 19 : 20) : (compact ? 34 : 48)
            case .radio: return RadioLayout.width + (compact ? 0 : 2)
            case .battery: return compact ? 35 : 54
            case .duplex: return 53
            case .upload, .download: return compact ? 53 : 63
            case .temperature: return compact ? 32 : 41
            case .today: return compact ? 49 : 55
            }
        }

        var description: String {
            switch self {
            case .bars(let level): return L("蜂窝信号 \(level) / 4", "Cellular signal \(level) of 4")
            case .network(let name): return name
            case .radio(let name, let level): return name + ", " + Part.bars(level).description
            case .duplex(let up, let down, let upFirst):
                let pair = [Part.upload(up).description, Part.download(down).description]
                return (upFirst ? pair : pair.reversed()).joined(separator: ", ")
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
        let fields: [Part?] = preferences.fields.map { field in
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

        // Use the configured order so missing telemetry in a middle slot cannot
        // unexpectedly regroup the two neighbours during a refresh.
        var parts: [Part] = []
        var previous: Part?
        for field in fields {
            defer { previous = field }
            guard let field else { continue }
            switch (previous, field) {
            case (.bars(let bars), .network(let name)), (.network(let name), .bars(let bars)):
                if RadioLayout.canCombine(name) {
                    parts[parts.count - 1] = .radio(name, bars)
                } else { parts.append(field) }
            case (.upload(let up), .download(let down)) where compact:
                parts[parts.count - 1] = .duplex(up, down, upFirst: true)
            case (.download(let down), .upload(let up)) where compact:
                parts[parts.count - 1] = .duplex(up, down, upFirst: false)
            default: parts.append(field)
            }
        }

        if let cache, cache.compact == compact && cache.parts == parts { return cache.image }
        let gap: CGFloat = compact ? 4 : 5
        let width: CGFloat = parts.isEmpty ? 18 :
            parts.reduce(2) { $0 + $1.width(compact: compact) } + CGFloat(parts.count - 1) * gap
        let image = template(width: width) { c, scale in
            if parts.isEmpty { brand(in: c) }
            c.translateBy(x: 1, y: 0)
            for part in parts {
                let span = part.width(compact: compact)
                c.saveGState()
                draw(part, width: span, compact: compact, scale: scale, in: c)
                c.restoreGState()
                c.translateBy(x: span + gap, y: 0)
            }
        }
        image.accessibilityDescription = parts.isEmpty ? "CiFi" : parts.map(\.description).joined(separator: ", ")
        cache = (parts, compact, image)
        return image
    }

    // Use the same proportional cell in the panel and menu. Charging is an
    // independent indicator and must never change or obscure the measured fill.
    static func batteryIcon(_ value: Int, charging: Bool?) -> NSImage {
        let active = charging == true
        if let cached = batteryCache, cached.level == value, cached.charging == active { return cached.image }
        let icon = template(width: 24) { c, _ in
            battery(value, charging: active, in: c)
        }
        icon.accessibilityDescription = Part.battery(value, charging).description
        batteryCache = (value, active, icon)
        return icon
    }

    /// The settings banner and popover use a double-size version of the same
    /// vector paths. Cache the result independently of changing transfer rates.
    static func radioIcon(_ name: String, level: Int) -> NSImage {
        if let hit = radioCache, hit.name == name, hit.level == level { return hit.image }
        let image = template(width: RadioLayout.width + 2, magnification: 2) { c, scale in
            c.translateBy(x: 1, y: 0)
            radio(name, level: level, scale: scale, in: c)
        }
        image.accessibilityDescription = Part.radio(name, level).description
        radioCache = (name, level, image)
        return image
    }

    private static let radioFont: NSFont = {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 13.7, weight: .bold)
        return font.fontDescriptor.withDesign(.rounded).flatMap {
            NSFont(descriptor: $0, size: font.pointSize)
        } ?? font
    }()

    private static func radio(_ name: String, level: Int, scale: CGFloat, in c: CGContext) {
        let label = NSAttributedString(string: name, attributes: [
            .font: radioFont, .kern: -radioFont.pointSize * 0.026, .foregroundColor: NSColor.black
        ])
        let line = CTLineCreateWithAttributedString(label)
        let box = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        guard box.width > 0, box.height > 0 else { return }
        // Center the actual glyph outlines rather than the text's line height.
        let fit = min(1, 18.5 / box.width)
        func snap(_ value: CGFloat) -> CGFloat { (value * scale).rounded() / scale }
        c.saveGState()
        c.translateBy(x: snap(9.6 - box.width * fit / 2), y: snap(11.6 - box.height / 2))
        c.scaleBy(x: fit, y: 1)
        c.textMatrix = .identity
        c.textPosition = CGPoint(x: -box.minX, y: -box.minY)
        CTLineDraw(line, c)
        c.restoreGState()

        for i in 0..<4 {
            let rect = CGRect(x: i * 5, y: 1, width: 4, height: 3)
            c.setAlpha(i < level ? 1 : 0.235)
            c.addPath(CGPath(roundedRect: rect, cornerWidth: 1.35, cornerHeight: 1.35, transform: nil))
            c.fillPath()
        }
    }

    private static func template(width: CGFloat, magnification: CGFloat = 1, draw: (CGContext, CGFloat) -> Void) -> NSImage {
        let size = NSSize(width: width * magnification, height: height * magnification)
        let image = NSImage(size: size)
        for backingScale: CGFloat in [1, 2] {
            let scale = backingScale * magnification
            guard let c = CGContext(data: nil, width: Int(width * scale), height: Int(height * scale),
                                    bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { continue }
            c.scaleBy(x: scale, y: scale)
            c.setFillColor(CGColor(gray: 0, alpha: 1))
            c.setStrokeColor(CGColor(gray: 0, alpha: 1))
            c.setLineJoin(.round)
            c.setLineCap(.round)
            draw(c, scale)
            guard let pixels = c.makeImage() else { continue }
            let rep = NSBitmapImageRep(cgImage: pixels)
            rep.size = size
            image.addRepresentation(rep)
        }
        image.isTemplate = true
        return image
    }

    private static func draw(_ part: Part, width: CGFloat, compact: Bool, scale: CGFloat, in c: CGContext) {
        @discardableResult
        func text(_ content: String, x: CGFloat, y: CGFloat, span: CGFloat,
                  size: CGFloat, weight: NSFont.Weight, alignedLeft: Bool = false) -> CGFloat {
            let font = NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
            let line = CTLineCreateWithAttributedString(NSAttributedString(
                string: content, attributes: [.font: font, .foregroundColor: NSColor.black]))
            let box = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
            guard box.width > 0, box.height > 0 else { return x }
            let fit = min(1, span / box.width)
            let left = x + (alignedLeft ? 0 : (span - box.width * fit) / 2)
            let start = (left * scale).rounded() / scale
            c.saveGState()
            c.translateBy(x: start,
                          y: ((y - font.capHeight / 2) * scale).rounded() / scale)
            c.scaleBy(x: fit, y: 1)
            c.textMatrix = .identity
            c.textPosition = .init(x: -box.minX, y: 0)
            CTLineDraw(line, c)
            c.restoreGState()
            return start
        }

        func label(_ value: String, after left: CGFloat = 0, bold: Bool = false) {
            let content = compact ? value.replacingOccurrences(of: " ", with: "\u{2009}") : value
            let start = text(content, x: left, y: height / 2, span: width - left,
                             size: compact ? 11.5 : 12.5, weight: bold ? .semibold : .medium)
            // Center the icon and value as one group, even for a short "0 B/s".
            if left > 0 { c.translateBy(x: start - left, y: 0) }
        }

        func rate(_ value: String, up: Bool, center: CGFloat) {
            let y = center + (up ? 3 : -3)
            c.saveGState()
            c.translateBy(x: 1, y: 0)
            defer { c.restoreGState() }
            c.setLineWidth(1.25)
            c.move(to: .init(x: 3.5, y: 2 * center - y))
            c.addLine(to: .init(x: 3.5, y: y))
            c.move(to: .init(x: 1, y: center))
            c.addLine(to: .init(x: 3.5, y: y))
            c.addLine(to: .init(x: 6, y: center))
            c.strokePath()
            // A fixed unit column keeps both directions aligned during refreshes.
            let parts = value.split(maxSplits: 1, whereSeparator: \.isWhitespace)
            guard parts.count == 2 else {
                text(value, x: 9, y: center, span: width - 10, size: 9.5, weight: .semibold)
                return
            }
            text(String(parts[0]), x: 9, y: center, span: 17, size: 9.5, weight: .semibold)
            c.setAlpha(0.87)
            text(String(parts[1]), x: 28, y: center, span: width - 30, size: 9.3, weight: .medium, alignedLeft: true)
        }

        switch part {
        case .radio(let name, let level):
            c.translateBy(x: (width - RadioLayout.width) / 2, y: 0)
            radio(name, level: level, scale: scale, in: c)
        case .duplex(let up, let down, let upFirst):
            rate(up, up: true, center: upFirst ? 13.5 : 4.5)
            rate(down, up: false, center: upFirst ? 4.5 : 13.5)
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
            if compact {
                // Keep the percentage inside the outline. The cap changes into a bolt
                // during charging without affecting the width of the status item.
                c.setLineWidth(1)
                c.addPath(CGPath(roundedRect: CGRect(x: 0.5, y: 1.5, width: 28, height: 15),
                                 cornerWidth: 4, cornerHeight: 4, transform: nil))
                c.strokePath()
                terminal(after: 29, charging: charging == true, in: c)
                text("\(value)%", x: 3, y: 9, span: 23, size: 11, weight: .semibold)
            } else {
                battery(value, charging: charging == true, in: c)
                text("\(value)%", x: 25, y: 9, span: 28, size: 12.5, weight: .medium, alignedLeft: true)
            }
        case .temperature(let text):
            label(compact ? text.replacingOccurrences(of: "°C", with: "°") : text)
        case .today(let text):
            label(text, after: 15)
            c.setLineWidth(1.4)
            c.addPath(CGPath(roundedRect: CGRect(x: 0.75, y: 3.25, width: 10.5, height: 10.5),
                             cornerWidth: 2, cornerHeight: 2, transform: nil))
            c.move(to: .init(x: 1, y: 10.5)); c.addLine(to: .init(x: 11, y: 10.5))
            for x: CGFloat in [3.5, 8.5] {
                c.move(to: .init(x: x, y: 12.7)); c.addLine(to: .init(x: x, y: 15))
            }
            c.strokePath()
        case .upload(let text), .download(let text):
            label(text, after: 12)
            let up = part == .upload(text)
            let top: CGFloat = up ? 14 : 4
            let shoulder: CGFloat = up ? 10.5 : 7.5
            c.setLineWidth(1.55)
            c.move(to: .init(x: 4.5, y: height - top)); c.addLine(to: .init(x: 4.5, y: top))
            c.move(to: .init(x: 1, y: shoulder)); c.addLine(to: .init(x: 4.5, y: top))
            c.addLine(to: .init(x: 8, y: shoulder))
            c.strokePath()
        }
    }

    private static func battery(_ value: Int, charging: Bool, in c: CGContext) {
        let width: CGFloat = 17
        c.setLineWidth(1)
        c.setAlpha(0.8)
        c.addPath(CGPath(roundedRect: CGRect(x: 0.5, y: 3.5, width: width - 1, height: 11),
                         cornerWidth: 2.8, cornerHeight: 2.8, transform: nil))
        c.strokePath()
        c.setAlpha(1)
        if value > 0 {
            let fill = max(1, (width - 4) * CGFloat(value) / 100)
            let radius = min(1.2, fill / 2)
            c.addPath(CGPath(roundedRect: CGRect(x: 2, y: 5, width: fill, height: 8),
                             cornerWidth: radius, cornerHeight: radius, transform: nil))
            c.fillPath()
        }
        terminal(after: width, charging: charging, in: c)
    }

    private static func terminal(after width: CGFloat, charging: Bool, in c: CGContext) {
        c.saveGState()
        c.translateBy(x: width + 1, y: 0)
        if charging {
            c.move(to: .init(x: 4.3, y: 15))
            c.addLine(to: .init(x: 0, y: 8))
            c.addLine(to: .init(x: 2, y: 8))
            c.addLine(to: .init(x: 0.8, y: 3))
            c.addLine(to: .init(x: 5, y: 10))
            c.addLine(to: .init(x: 3, y: 10))
            c.closePath()
        } else {
            c.addPath(CGPath(roundedRect: CGRect(x: 0, y: 6.5, width: 2, height: 5),
                             cornerWidth: 1, cornerHeight: 1, transform: nil))
        }
        c.fillPath()
        c.restoreGState()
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
