import SwiftUI

/// Tether's colours, from the icon: mint into deep sea green, on an ink-green night. Connected is
/// the brand colour itself, so the app glows when it does its job; a relayed path reads as sand
/// (working, not ideal), not as a warning.
enum Tide {
    static let mint = Color(red: 0.24, green: 0.94, blue: 0.68)       // #3DF0AE
    static let sea = Color(red: 0.03, green: 0.52, blue: 0.49)        // #07857C
    static let lagoon = Color(red: 0.06, green: 0.73, blue: 0.62)     // #0FBA9E
    /// Relayed (DERP) paths, waiting states.
    static let sand = Color(red: 0.96, green: 0.78, blue: 0.45)       // #F5C773
    /// Errors: something the user has to look at.
    static let coral = Color(red: 1.00, green: 0.48, blue: 0.40)      // #FF7A66
    static let night = Color(red: 0.027, green: 0.051, blue: 0.047)   // #070D0C
    static let surface = Color(red: 0.059, green: 0.094, blue: 0.086) // #0F1816
    static let raised = Color(red: 0.090, green: 0.133, blue: 0.122)  // #17221F
    static let quiet = Color.white.opacity(0.55)
    static let hairline = Color.white.opacity(0.08)

    static let gradient = LinearGradient(colors: [mint, sea], startPoint: .topLeading, endPoint: .bottomTrailing)

    /// Colour of a peer's path: direct is the good case, relay works but costs, offline is quiet.
    static func path(_ peer: CoreStatus.Node) -> Color {
        !peer.online ? quiet.opacity(0.5) : (peer.isDirect ? mint : sand)
    }
}

/// The primary action, a glowing capsule (Stride's button in Tether's colours).
struct TideButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(.title3, design: .rounded).weight(.heavy))
            .foregroundStyle(Tide.night)
            .frame(maxWidth: .infinity, minHeight: 56)
            .background(Tide.gradient, in: .capsule)
            .shadow(color: Tide.mint.opacity(configuration.isPressed ? 0.15 : 0.35), radius: 18, y: 6)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.snappy(duration: 0.15), value: configuration.isPressed)
    }
}

/// A dark card on the night background.
struct TideCard: ViewModifier {
    var radius: CGFloat = 22
    func body(content: Content) -> some View {
        content
            .background(Tide.surface, in: .rect(cornerRadius: radius))
            .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(Tide.hairline))
    }
}

extension View {
    func tideCard(radius: CGFloat = 22) -> some View { modifier(TideCard(radius: radius)) }

    /// Forms and lists on the night background with surface rows.
    func tideList() -> some View {
        scrollContentBackground(.hidden).background(Tide.night.ignoresSafeArea())
    }
}

/// The mark from the icon, drawn live: nodes on a grid, and the tether from this device (the ring,
/// bottom left) through the tailnet. `progress` draws the cable in (0...1), `lit` the far nodes.
struct TetherMark: View {
    var progress: CGFloat = 1
    var lit: Bool = true
    var color: Color = .white

    var body: some View {
        Canvas { ctx, size in
            let s = min(size.width, size.height) / 1024
            func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * s, y: y * s) }
            func dot(_ c: CGPoint, _ r: CGFloat) -> Path { Path(ellipseIn: CGRect(x: c.x - r * s, y: c.y - r * s, width: 2 * r * s, height: 2 * r * s)) }
            let grid: [CGFloat] = [292, 512, 732]
            for y in grid { for x in grid { ctx.fill(dot(p(x, y), 64), with: .color(color.opacity(0.22))) } }

            var cable = Path()
            cable.move(to: p(292, 732))
            cable.addCurve(to: p(512, 512), control1: p(430, 732), control2: p(512, 650))
            cable.addCurve(to: p(732, 292), control1: p(512, 374), control2: p(594, 292))
            ctx.stroke(cable.trimmedPath(from: 0, to: progress), with: .color(color),
                       style: StrokeStyle(lineWidth: 50 * s, lineCap: .round))
            if lit {
                if progress >= 0.5 { ctx.fill(dot(p(512, 512), 64), with: .color(color)) }
                if progress >= 0.99 { ctx.fill(dot(p(732, 292), 64), with: .color(color)) }
            }
            ctx.stroke(dot(p(292, 732), 90), with: .color(color), lineWidth: 36 * s)
            ctx.fill(dot(p(292, 732), 42), with: .color(color))
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}
