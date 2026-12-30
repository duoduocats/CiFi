import SwiftUI

/// A single, static line drawing for the quiet space at the foot of the sidebar.
/// It never represents device telemetry.
struct SignalSignature: View {
    @Environment(\.colorScheme) private var appearance

    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width/160, y: size.height/92)
            let accent = CiFiStyle.accent
            let ink = CiFiStyle.cobalt
            let edges = StrokeStyle(lineWidth: 1.65, lineCap: .round, lineJoin: .round)
            func point(_ x: Double,_ y: Double) -> CGPoint { CGPoint(x:x, y:y) }

            func current(_ fraction: Double) -> Path {
                var wave = Path()
                let f = fraction
                wave.move(to: point(-4,45 + 47*f))
                wave.addCurve(to: point(164, 51 + 21*f),
                              control1: point(50,28+73*f),control2: point(89,100-46*f))
                return wave
            }

            var head = Path()
            head.move(to: point(39,57))
            head.addQuadCurve(to: point(39,39), control:point(34,51))
            head.addCurve(to:point(42,17), control1:point(39,31),control2:point(36,16))
            head.addCurve(to:point(57,27), control1:point(46,17),control2:point(53,23))
            head.addQuadCurve(to:point(73,27), control:point(65,25))
            head.addCurve(to:point(88,17), control1:point(78,23),control2:point(84,17))
            head.addCurve(to:point(91,39), control1:point(94,16),control2:point(91,32))
            head.addQuadCurve(to:point(90,68), control:point(97,54))
            head.addLine(to:point(39,65))
            head.closeSubpath()
            let tone = appearance == .dark ? CiFiStyle.mist : Color.white
            context.translateBy(x: -1, y: 2)
            context.fill(head, with: .linearGradient(Gradient(colors:[tone, CiFiStyle.mist]),
                         startPoint:point(60,14),endPoint:point(60,59)))
            context.stroke(head, with:.color(accent.opacity(0.7)), style:edges)

            var features = Path()
            for x in [53.0,76.0] {
                features.move(to: point(x-4,43))
                features.addQuadCurve(to:point(x+4,43), control:point(x,48))
            }
            features.move(to:point(61,48))
            features.addQuadCurve(to:point(64.5,47),control:point(63.5,49.7))
            features.addQuadCurve(to:point(68,48),control:point(65.5,49.7))
            context.stroke(features, with: .color(ink), style: edges)
            var whiskers = Path()
            for x in [-1.0,1.0] {
                whiskers.move(to:point(65+22*x,47))
                whiskers.addLine(to:point(65+33*x,45))
                whiskers.move(to:point(65+22*x,50))
                whiskers.addLine(to:point(65+31*x,52))
            }
            context.stroke(whiskers,with: .color(accent.opacity(0.6)),style:StrokeStyle(lineWidth:1.2,lineCap:.round))
            for i in 0...2 {
                var echo = Path()
                let r = Double(i)*6+6
                echo.addArc(center:point(99, 26), radius:r, startAngle:.degrees(-78),endAngle:.degrees(-9),clockwise:false)
                context.stroke(echo,with:.color(accent.opacity(0.85-Double(i)*0.16)),style:edges)
            }

            var blanket = current(0)
            blanket.addLine(to:point(164,95))
            blanket.addLine(to:point(-4,95))
            blanket.closeSubpath()
            context.fill(blanket,with:.color(CiFiStyle.mist))
            context.stroke(current(0), with:.color(accent.opacity(0.76)), lineWidth:1.45)
            context.clip(to:blanket)
            for i in 1...10 {
                context.opacity = 0.5-0.027*Double(i)
                let t = Double(i)/10
                context.stroke(current(t),with:.linearGradient(Gradient(colors:[CiFiStyle.sky, accent, CiFiStyle.aqua]),
                               startPoint:point(0,0), endPoint:point(150,0)),lineWidth:0.88)
            }
        }
        .frame(height: 92)
        .mask(LinearGradient(stops: [.init(color:.black,location:0.70),.init(color:.clear,location:1)],
                             startPoint:.top,endPoint:.bottom))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
