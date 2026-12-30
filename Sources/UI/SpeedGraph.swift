import SwiftUI

/// The latest sample anchors both traces. There is no separate chart clock.
struct SpeedGraph: View {
    let unit: TrafficUnit
    private let segments: [[SpeedSample]]
    private let downPeak: Double
    private let upPeak: Double
    @State private var selection: Date?
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate
    @Environment(\.colorSchemeContrast) private var contrast

    init(samples: [SpeedSample], unit: TrafficUnit) {
        self.unit = unit
        var runs: [[SpeedSample]] = []
        var down = 0.0, up = 0.0
        var previous: Date?
        if let end = samples.last?.date {
            for sample in samples {
                guard (0...TrafficStatistics.historySeconds).contains(end.timeIntervalSince(sample.date)),
                      sample.down.isFinite, sample.up.isFinite, min(sample.down, sample.up) >= 0 else {
                    previous = nil
                    continue
                }
                let delta = previous.map { sample.date.timeIntervalSince($0) } ?? 0
                if delta <= 0 || delta > TrafficStatistics.maximumLineGap { runs.append([]) }
                runs[runs.count - 1].append(sample)
                previous = sample.date
                down = max(down, sample.down)
                up = max(up, sample.up)
            }
        }
        segments = runs
        downPeak = down
        upPeak = up
    }

    var body: some View {
        if let last = segments.last?.last {
            let hover = selection.flatMap { date in segments.joined().first { $0.date == date } }
            VStack(spacing: 4) {
                GeometryReader { geometry in
                    Canvas { context, size in
                        let area = CGRect(origin: .zero, size: size).insetBy(dx: 5, dy: 6)
                        guard area.width > 0, area.height > 0 else { return }
                        draw(in: area, context: &context, last: last, hover: hover)
                    }
                    .contentShape(Rectangle())
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let point):
                            let fraction = min(1, max(0, (point.x - 5) / max(1, geometry.size.width - 10)))
                            let date = last.date.addingTimeInterval((Double(fraction) - 1) * TrafficStatistics.historySeconds)
                            let nearest = nearestDate(to: date)
                            if selection != nearest { selection = nearest }
                        case .ended: selection = nil
                        }
                    }
                }
                axis(hover)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(L("最近 60 秒上下行速率", "Upload and download rates for the last 60 seconds"))
            .accessibilityValue(L("下载峰值 \(rate(downPeak))，上传峰值 \(rate(upPeak))",
                                  "Peak download \(rate(downPeak)), peak upload \(rate(upPeak))"))
        }
    }

    private func rate(_ value: Double) -> String { unit.format(value, rate: true) }

    private func nearestDate(to date: Date) -> Date? {
        let nearest = segments.joined().min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
        guard let nearest, abs(nearest.date.timeIntervalSince(date)) <= TrafficStatistics.maximumLineGap / 2 else { return nil }
        return nearest.date
    }

    private func axis(_ hover: SpeedSample?) -> some View {
        HStack(spacing: 4) {
            if let hover {
                Text(hover.date, format: .dateTime.hour().minute().second())
                Spacer(minLength: 0)
                Label(rate(hover.down), systemImage: "arrow.down").foregroundStyle(CiFiStyle.accent)
                Spacer(minLength: 0)
                Label(rate(hover.up), systemImage: "arrow.up").foregroundStyle(CiFiStyle.teal)
            } else {
                Text(L("60 秒前", "60s ago"))
                Spacer(minLength: 0)
                Text(L("现在", "Now"))
            }
        }
        .overlay {
            if hover == nil { Text(L("30 秒前", "30s ago")) }
        }
        .foregroundStyle(hover == nil ? CiFiStyle.muted : CiFiStyle.ink)
        .font(.system(size: 11.5, weight: .medium).monospacedDigit())
        .lineLimit(1).minimumScaleFactor(0.78)
        .frame(height: 16)
    }

    private func draw(in area: CGRect, context: inout GraphicsContext, last: SpeedSample, hover: SpeedSample?) {
        let peak = max(downPeak, upPeak, 1)
        let active = hover ?? last
        func x(_ date: Date) -> CGFloat {
            area.maxX - area.width * CGFloat(last.date.timeIntervalSince(date) / TrafficStatistics.historySeconds)
        }
        func position(_ sample: SpeedSample, _ key: KeyPath<SpeedSample, Double>) -> CGPoint {
            CGPoint(x: x(sample.date), y: area.maxY - area.height * CGFloat(sample[keyPath: key] / peak))
        }
        for y in [area.minY, area.midY, area.maxY] {
            var guide = Path()
            guide.move(to: .init(x: area.minX, y: y))
            guide.addLine(to: .init(x: area.maxX, y: y))
            context.stroke(guide, with: .color(CiFiStyle.grid.opacity(0.8)),
                           style: StrokeStyle(lineWidth: 0.7, dash: y == area.maxY ? [] : [2, 4]))
        }
        func trace(_ key: KeyPath<SpeedSample, Double>, color: Color, upload: Bool) {
            var stroke = Path(), wash = Path()
            for run in segments {
                let points = run.map { position($0, key) }
                guard let first = points.first, let end = points.last else { continue }
                if points.count == 1 {
                    let dot = CGRect(x: first.x - 1.7, y: first.y - 1.7, width: 3.4, height: 3.4)
                    context.fill(Path(ellipseIn: dot), with: .color(color))
                    continue
                }
                var curve = Self.curve(points)
                stroke.addPath(curve)
                curve.addLine(to: .init(x: end.x, y: area.maxY))
                curve.addLine(to: .init(x: first.x, y: area.maxY))
                curve.closeSubpath()
                wash.addPath(curve)
            }
            let alpha = upload ? 0.13 : 0.20
            let gradient = Gradient(colors: [color.opacity(alpha), color.opacity(0.015)])
            context.fill(wash, with: .linearGradient(gradient, startPoint: .init(x: area.minX, y: area.minY),
                                                      endPoint: .init(x: area.minX, y: area.maxY)))
            let weight: CGFloat = contrast == .increased ? 2.4 : (upload ? 1.65 : 1.95)
            context.stroke(stroke, with: .color(color),
                           style: StrokeStyle(lineWidth: weight, lineCap: .round, lineJoin: .round,
                                              dash: upload && differentiate ? [4, 3] : []))
        }
        trace(\.down, color: CiFiStyle.accent, upload: false)
        trace(\.up, color: CiFiStyle.teal, upload: true)
        if let hover {
            let marker = CGRect(x: x(hover.date) - 0.5, y: area.minY, width: 1, height: area.height)
            context.fill(Path(marker), with: .color(CiFiStyle.secondary.opacity(0.55)))
        }
        func dot(_ point: CGPoint, _ color: Color, radius: CGFloat) {
            let rect = CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)
            context.fill(Path(ellipseIn: rect), with: .color(color))
        }
        let down = position(active, \.down), up = position(active, \.up)
        let size: CGFloat = hover == nil ? 3 : 3.5
        if abs(down.y - up.y) < 1 {
            dot(down, CiFiStyle.accent, radius: size + 1.5)
            dot(up, CiFiStyle.surface, radius: size)
            dot(up, CiFiStyle.teal, radius: size - 1)
        } else {
            dot(down, CiFiStyle.surface, radius: size + 1.3)
            dot(down, CiFiStyle.accent, radius: size)
            dot(up, CiFiStyle.teal, radius: size)
            dot(up, CiFiStyle.surface, radius: size - 1.6)
        }
    }

    /// Shared monotone Hermite tangents. At extrema they are zero, and on
    /// slopes each handle stays within the measured range of its own interval.
    private static func curve(_ points: [CGPoint]) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        func slope(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
            b.x > a.x ? (b.y - a.y) / (b.x - a.x) : 0
        }
        func tangent(_ i: Int) -> CGFloat {
            if i == 0 { return slope(points[0], points[1]) }
            if i == points.count - 1 { return slope(points[i - 1], points[i]) }
            let a = slope(points[i - 1], points[i]), b = slope(points[i], points[i + 1])
            return a * b > 0 ? 2 * a * b / (a + b) : 0
        }
        for i in points.indices.dropFirst() {
            let a = points[i - 1], b = points[i]
            let dx = (b.x - a.x) / 3
            path.addCurve(to: b, control1: .init(x: a.x + dx, y: a.y + dx * tangent(i - 1)),
                          control2: .init(x: b.x - dx, y: b.y - dx * tangent(i)))
        }
        return path
    }
}
