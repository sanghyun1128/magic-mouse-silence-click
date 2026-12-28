import SwiftUI
import MagicMouseCore

struct GripMap: View {
    let spots: [GripAnalysis.Spot]
    let pair: GripAnalysis.Pair?
    let config: TapRecognizerConfig
    let finish: MouseFinish

    var body: some View {
        Canvas { context, size in
            let dark = finish == .black
            func point(_ x: Float, _ y: Float) -> CGPoint {
                MagicMouseBody.point(x: CGFloat(x), y: CGFloat(y), in: size)
            }
            // Cluster samples near the curved ends of the shell.
            func latitude(_ i: Int, rear: Float) -> Float {
                rear + (1 - rear) * (1 - cos(Float(i) * .pi / 120)) / 2
            }
            func outline(inner: Bool) -> Path {
                let rear = inner ? config.rearPalmExclusionY : 0
                var path = Path()
                for i in 0...120 {
                    let y = latitude(i, rear: rear)
                    let x = inner ? config.sideMargins(at: y).left : 0
                    if i == 0 { path.move(to: point(x, y)) } else { path.addLine(to: point(x, y)) }
                }
                for i in (0...120).reversed() {
                    let y = latitude(i, rear: rear)
                    path.addLine(to: point(inner ? 1 - config.sideMargins(at: y).right : 1, y))
                }
                path.closeSubpath()
                return path
            }
            let shell = outline(inner: false)
            let active = outline(inner: true)
            let shades: [Double] = dark
                ? [0.28, 0.39, 0.36, 0.24, 0.16, 0.10]
                : [0.91, 0.995, 0.975, 0.94, 0.91, 0.935]
            let stops = zip(shades, [0.0, 0.08, 0.25, 0.50, 0.76, 1]).map {
                Gradient.Stop(color: Color(white: $0.0), location: $0.1)
            }
            context.fill(shell, with: .linearGradient(Gradient(stops: stops),
                startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            var rim = context
            rim.clip(to: shell)
            rim.stroke(shell, with: .color(.black.opacity(dark ? 0.16 : 0.05)), lineWidth: 5)
            rim.stroke(shell, with: .color(Color(white: dark ? 0.55 : 0.67)), lineWidth: 1.6)
            // Use the symbol's drawing bounds instead of a font's line box.
            // Leave clearance for the default rear exclusion line at 80%.
            let logoWidth = size.width * 0.19
            let logoHeight = logoWidth * 1.22
            var logo = context.resolve(Image(systemName: "apple.logo"))
            logo.shading = .color(Color(white: dark ? 0.45 : 0.67))
            context.draw(logo, in: CGRect(x: (size.width - logoWidth) / 2,
                y: size.height * 0.73 - logoHeight / 2, width: logoWidth, height: logoHeight))
            var zones = shell
            zones.addPath(active)
            let boundary = dark ? Color(red: 0.12, green: 0.9, blue: 0.83)
                                : Color(red: 0, green: 0.54, blue: 0.54)
            context.fill(zones, with: .color(boundary.opacity(0.17)), style: FillStyle(eoFill: true))
            context.stroke(active, with: .color(boundary), style: StrokeStyle(lineWidth: 1.1, dash: [4, 3]))
            let orange = dark ? Color(red: 1, green: 0.67, blue: 0.22) : .orange
            let blue = dark ? Color(red: 0.22, green: 0.65, blue: 1) : .blue
            let purple = dark ? Color(red: 0.87, green: 0.53, blue: 1) : .purple
            if let pair {
                let support = point(pair.support.x, pair.support.y)
                let tap = point(pair.tap.x, pair.tap.y)
                var line = Path()
                line.move(to: support)
                line.addLine(to: tap)
                context.stroke(line, with: .color(orange), style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
                let ring = CGRect(x: support.x - 11, y: support.y - 11, width: 22, height: 22)
                context.fill(Path(ellipseIn: ring), with: .color(orange.opacity(0.18)))
                context.stroke(Path(ellipseIn: ring), with: .color(orange), lineWidth: 2)
            }
            for spot in spots {
                let position = point(spot.point.x, spot.point.y)
                let radius = min(13, 3 + CGFloat(log2(Double(spot.count))) * 1.6)
                let rect = CGRect(x: position.x - radius, y: position.y - radius,
                                  width: 2 * radius, height: 2 * radius)
                switch spot.kind {
                case .tap:
                    context.fill(Path(ellipseIn: rect), with: .color(blue.opacity(dark ? 0.88 : 0.75)))
                case .resting:
                    context.stroke(Path(ellipseIn: rect), with: .color(orange), lineWidth: 2)
                case .excluded:
                    var cross = Path()
                    cross.move(to: rect.origin)
                    cross.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
                    cross.move(to: CGPoint(x: rect.minX, y: rect.maxY))
                    cross.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
                    context.stroke(cross, with: .color(purple), lineWidth: 2)
                }
            }
        }
        .frame(width: 243 * MagicMouseBody.aspectRatio, height: 243)
        .shadow(color: .black.opacity(0.20), radius: 5, y: 3)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .accessibilityLabel("마우스 접촉 분포. 위쪽은 앞쪽이며 청록색은 탭 제외 영역입니다.")
    }
}
