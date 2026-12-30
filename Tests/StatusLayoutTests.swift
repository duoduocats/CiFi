import AppKit

@MainActor func testStatusLayout() {
    var sample = DeviceSnapshot(network: "5G", signalBars: 4, battery: 86, charging: false,
                                temperature: 37, todayBytes: 2_400_000_000)
    let rates = SpeedSample(date: .now, down: 3_800_000, up: 703_000)
    let slow = SpeedSample(date: .now, down: 0, up: 0)
    let high = SpeedSample(date: .now, down: 999_900, up: 1_200_000_000)
    func render(_ fields: [MenuField], compact: Bool = false, speed: SpeedSample? = nil,
                unit: TrafficUnit = .decimal) -> NSImage {
        var p = Preferences()
        p.fields = fields
        p.compact = compact
        p.unit = unit
        return StatusImage.draw(sample, speed: speed, preferences: p)
    }
    func alpha(_ image: NSImage, _ scale: Int) -> [Int] {
        let rep = image.representations.first { $0.pixelsHigh == 18 * scale } as! NSBitmapImageRep
        precondition(image.isTemplate && rep.pixelsWide == Int(image.size.width) * scale)
        return (0..<rep.pixelsWide).map { x in
            (0..<rep.pixelsHigh).reduce(0) { total,y in
                total + Int((rep.colorAt(x:x,y:y)?.alphaComponent ?? 0) * 255)
            }
        }
    }

    let defaults: [MenuField] = [.signal, .network, .battery]
    let full = render(defaults)
    let compact = render(defaults,compact:true)
    precondition(full.size == NSSize(width:83,height:18))
    precondition(compact.size == NSSize(width:61,height:18))
    precondition(render(defaults,compact:true) === compact, "No redraw when menu content is unchanged")
    precondition(render([.network,.signal,.battery]).size == full.size)
    precondition(render([.signal,.battery,.network]).size.width > full.size.width)
    precondition(render([.signal,.upload,.network]).size.width > render([.signal,.network]).size.width,
                 "Temporarily missing rates must not join items the user moved apart")
    for mode in [false,true] {
        var last = [0,0]
        for level in 0...4 {
            sample.signalBars = level
            let icon = render([.signal,.network],compact:mode)
            precondition(icon.accessibilityDescription?.contains("\(level) / 4") == true)
            for scale in 1...2 {
                let values = alpha(icon,scale)
                let coverage = values.reduce(0,+)
                precondition(coverage > last[scale-1], "Each additional lit bar must be visible")
                last[scale-1] = coverage
                precondition(values.first == 0 && values.last == 0)
            }
        }
        let base = mode ? compact : full
        for generation in ["2G","3G","4G","5G"] {
            for value in [0,1,9,10,87,99,100] {
                for charging in [true,false] {
                    sample.network = generation
                    sample.battery = value
                    sample.charging = charging
                    let menu = render(defaults,compact:mode)
                    let description = menu.accessibilityDescription ?? ""
                    precondition(menu.size == base.size && description.contains(generation) && description.contains("\(value)%"))
                }
            }
        }
        let six = defaults + [.upload,.download,.today]
        let all = render(six, compact: mode, speed: rates)
        precondition(all.size.width == (mode ? 171 : 279))
        precondition(all.size == render(six, compact: mode, speed: slow).size)
        for scale in 1...2 {
            // Changing bar count must not touch the centered network label.
            sample.signalBars = 0
            let empty = render([.network, .signal], compact: mode)
            sample.signalBars = 4
            let strong = render([.network, .signal], compact: mode)
            func top(_ icon: NSImage) -> [CGFloat] {
                let pixels = icon.representations.first { $0.pixelsHigh == 18 * scale } as! NSBitmapImageRep
                return (0..<pixels.pixelsWide).map { x in
                    (0 ..< 10 * scale).reduce(0) { $0 + (pixels.colorAt(x:x,y:$1)?.alphaComponent ?? 0) }
                }
            }
            let label = top(strong)
            precondition(label == top(empty) && label.contains(where: { $0 > 0 }))
            let cols = alpha(all, scale)
            precondition(cols.first == 0 && cols.last == 0)
        }
        let pair = [MenuField.upload,.download]
        for unit in TrafficUnit.allCases {
            let first = render(pair,compact:mode,speed:rates,unit:unit)
            let reversed = render(pair.reversed(),compact:mode,speed:rates,unit:unit)
            precondition(first.size == reversed.size && first.accessibilityDescription != reversed.accessibilityDescription)
            precondition(first.size == render(pair,compact:mode,speed:high,unit:unit).size)
            precondition(first.size == render(pair,compact:mode,speed:slow,unit:unit).size)
            precondition(first.accessibilityDescription?.contains(unit.format(rates.down,rate:true)) == true)
            precondition((first.size.width < 70) == mode)
        }
    }
    // The four equal-size ticks sit below the label. Check each center
    // and the transparent gap to its right, including the doubled panel art.
    for family in ["2G", "3G", "4G", "5G", "NR"] {
        sample.network = family
        for level in 0...4 {
            sample.signalBars = level
            let tray = render([.network, .signal], compact: true)
            let regular = render([.signal, .network])
            let panel = StatusImage.radioIcon(family, level: level)
            precondition(panel === StatusImage.radioIcon(family, level: level))
            precondition(panel.accessibilityDescription == tray.accessibilityDescription)
            precondition(panel.isTemplate && panel.size == NSSize(width: 44, height: 36))
            for (icon, inset, factor) in [(tray, 1, 1), (regular, 2, 1), (panel, 1, 2)] {
                for backing in 1...2 {
                    let unit = factor * backing
                    let rep = icon.representations.first { $0.pixelsHigh == 18 * unit } as! NSBitmapImageRep
                    for i in 0..<4 {
                        let start = (inset + i * 5) * unit
                        let y = rep.pixelsHigh - 3 * unit
                        let tick = rep.colorAt(x: start + 2 * unit, y: y)!.alphaComponent
                        precondition(i < level ? tick > 0.98 : (0.22...0.25).contains(tick))
                        precondition(rep.colorAt(x: start + 4 * unit, y: y)!.alphaComponent == 0)
                    }
                }
            }
        }
    }
    sample.network = "5G"
    // A charging indicator must not change the level shown inside the cell.
    // Check the actual template pixels so a fixed "full" artwork fails the test.
    for scale in 1...2 {
        let body = 17 * scale
        var previous = -1
        for value in [0, 10, 25, 50, 69, 75, 90, 100] {
            let unpowered = StatusImage.batteryIcon(value, charging: false)
            let powered = StatusImage.batteryIcon(value, charging: true)
            let panel = alpha(powered, scale)
            let other = alpha(unpowered, scale)
            precondition(panel.prefix(body) == other.prefix(body) && panel != other)
            let coverage = panel.prefix(body).reduce(0,+)
            precondition(coverage > previous)
            previous = coverage

            sample.battery = value
            sample.charging = true
            let regular = alpha(render([.battery]), scale)
            precondition(regular.dropFirst(scale).prefix(panel.count).elementsEqual(panel))
            precondition(regular.first == 0 && regular.last == 0)
            if value == 69 {
                // Sample the actual fill, excluding the outline and terminal.
                let rep = powered.representations.first { $0.pixelsHigh == 18 * scale } as! NSBitmapImageRep
                let fill = (2 * scale ..< 15 * scale).reduce(CGFloat.zero) { total,x in
                    total + (rep.colorAt(x:x,y:9 * scale)?.alphaComponent ?? 0)
                }
                precondition(abs(fill / CGFloat(13 * scale) - 0.69) < 0.01)
            }
        }
    }
    sample.network = "5G NSA"
    precondition(render(defaults).accessibilityDescription?.contains("5G NSA") == true)
    sample.network = nil
    precondition(render(defaults).size == render([.signal,.battery]).size)
    sample.network = "5G"
    sample.signalBars = nil
    precondition(render(defaults).size == render([.network,.battery]).size)
    sample = DeviceSnapshot()
    precondition(render(defaults).accessibilityDescription == "CiFi")
    print("Menu layout passed: 83/61 pt, 1x/2x, 0–4 bars, standalone fields, order, units and stable digits")
}
