import SwiftUI

/// Four-pointed star with concave sides.
struct SparkleShape: Shape {
    var pinch: CGFloat = 0.0 // 0 = control at center (sharp), up to ~0.3 for rounder sides

    func path(in r: CGRect) -> Path {
        let c = CGPoint(x: r.midX, y: r.midY)
        let w = r.width / 2, h = r.height / 2
        let k = pinch
        var p = Path()
        p.move(to: CGPoint(x: c.x, y: c.y - h))
        p.addQuadCurve(to: CGPoint(x: c.x + w, y: c.y), control: CGPoint(x: c.x + w * k, y: c.y - h * k))
        p.addQuadCurve(to: CGPoint(x: c.x, y: c.y + h), control: CGPoint(x: c.x + w * k, y: c.y + h * k))
        p.addQuadCurve(to: CGPoint(x: c.x - w, y: c.y), control: CGPoint(x: c.x - w * k, y: c.y + h * k))
        p.addQuadCurve(to: CGPoint(x: c.x, y: c.y - h), control: CGPoint(x: c.x - w * k, y: c.y - h * k))
        p.closeSubpath()
        return p
    }
}

/// The app mark: a dark squircle holding a luminous orbit and a star.
struct AppLogo: View {
    var size: CGFloat = 34

    var body: some View {
        let radius = size * 0.235
        ZStack {
            // Body
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(LinearGradient(colors: [Color(hex: 0x231C4D), Color(hex: 0x0E0C1F)],
                                     startPoint: .top, endPoint: .bottom))

            // Inner aura
            Circle()
                .fill(RadialGradient(colors: [Color(hex: 0x7B6CFF).opacity(0.55), .clear],
                                     center: .center, startRadius: 0, endRadius: size * 0.42))
                .frame(width: size * 0.9, height: size * 0.9)

            // Orbit ring (glow + crisp)
            orbit.blur(radius: size * 0.05).opacity(0.9)
            orbit

            // Star
            SparkleShape(pinch: 0.08)
                .fill(LinearGradient(colors: [.white, Color(hex: 0xDCD6FF)], startPoint: .top, endPoint: .bottom))
                .frame(width: size * 0.34, height: size * 0.34)
                .shadow(color: .white.opacity(0.7), radius: size * 0.04)
            SparkleShape(pinch: 0.08)
                .fill(.white.opacity(0.9))
                .frame(width: size * 0.11, height: size * 0.11)
                .offset(x: size * 0.2, y: -size * 0.2)

            // Glass highlight + edge
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(LinearGradient(colors: [.white.opacity(0.16), .clear], startPoint: .top, endPoint: .center))
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(LinearGradient(colors: [.white.opacity(0.35), .white.opacity(0.05)],
                                             startPoint: .top, endPoint: .bottom), lineWidth: max(0.5, size * 0.012))
        }
        .frame(width: size, height: size)
        .compositingGroup()
    }

    private var orbit: some View {
        Circle()
            .stroke(AngularGradient(colors: Palette.brand + [Palette.brand[0]], center: .center),
                    style: StrokeStyle(lineWidth: size * 0.065, lineCap: .round))
            .frame(width: size * 0.6, height: size * 0.6)
            .rotation3DEffect(.degrees(58), axis: (x: 1, y: 0.15, z: 0))
            .rotationEffect(.degrees(-22))
    }
}
