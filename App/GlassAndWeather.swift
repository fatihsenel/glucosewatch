import SwiftUI

// MARK: - Liquid Glass surfaces

extension View {
    /// A card's surface: Liquid Glass on watchOS 26, the flat translucent fill before.
    func cardSurface(cornerRadius: CGFloat = 12, opacity: Double = 0.08) -> some View {
        modifier(CardSurface(cornerRadius: cornerRadius, opacity: opacity))
    }

    /// A small pill: tinted glass on watchOS 26, a tinted capsule before.
    func pillSurface(_ fill: Color) -> some View {
        modifier(PillSurface(fill: fill))
    }
}

private struct CardSurface: ViewModifier {
    let cornerRadius: CGFloat
    let opacity: Double

    func body(content: Content) -> some View {
        if #available(watchOS 26.0, *) {
            content.glassEffect(.regular, in: .rect(cornerRadius: cornerRadius))
        } else {
            content.background(RoundedRectangle(cornerRadius: cornerRadius).fill(.white.opacity(opacity)))
        }
    }
}

private struct PillSurface: ViewModifier {
    let fill: Color

    func body(content: Content) -> some View {
        if #available(watchOS 26.0, *) {
            content.glassEffect(.regular.tint(fill), in: .capsule)
        } else {
            content.background(Capsule().fill(fill))
        }
    }
}

// MARK: - Liquid dial

/// Liquid in the dial at your place on the 40–300 scale, with a wave, a few
/// bubbles, a ripple on each new reading, and a surface that leans as you
/// tilt your wrist. Still with Reduce Motion or a dimmed screen.
struct LiquidDial: View {
    let mgdl: Double
    let tint: Color
    /// Bumped on each new reading.
    let readingTick: Int
    @ObservedObject private var tilt = WristTilt.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isLuminanceReduced) private var dimmed
    @State private var start = Date.now
    @State private var lastReading = Date.distantPast
    @State private var shownLevel: Double?

    static func level(_ mgdl: Double) -> Double { min(max((mgdl - 40) / 260, 0.06), 0.94) }

    var body: some View {
        let still = reduceMotion || dimmed
        TimelineView(.animation(minimumInterval: 1 / 15, paused: still)) { context in
            let t = still ? 0 : context.date.timeIntervalSince(start)
            let ripple = still ? 9 : context.date.timeIntervalSince(lastReading)
            let level = shownLevel ?? Self.level(mgdl)
            let lean = still ? 0 : -tilt.x
            Canvas { ctx, size in
                let side = min(size.width, size.height)
                let box = CGRect(x: (size.width - side) / 2, y: (size.height - side) / 2, width: side, height: side)
                ctx.clip(to: Path(ellipseIn: box))
                let surface = { (x: Double, phase: Double, amp: Double) -> Double in
                    let u = (x - box.minX) / side
                    var y = (1 - level) + (u - 0.5) * lean * 0.4
                    y += amp * (0.010 * sin(u * 9 + t * 1.8 + phase) + 0.006 * sin(u * 17 - t * 2.4 + phase))
                    if ripple < 2.5 {
                        let d = abs(u - 0.5)
                        let reach = ripple * 0.35 + 0.05
                        y += 0.022 * exp(-ripple * 1.6) * sin(d * 42 - ripple * 13) * max(0, 1 - d / reach)
                    }
                    return box.minY + y * side
                }
                func water(_ phase: Double, _ amp: Double) -> Path {
                    var p = Path()
                    p.move(to: CGPoint(x: box.minX, y: box.maxY))
                    for i in 0...40 {
                        let x = box.minX + side * Double(i) / 40
                        p.addLine(to: CGPoint(x: x, y: surface(x, phase, amp)))
                    }
                    p.addLine(to: CGPoint(x: box.maxX, y: box.maxY))
                    p.closeSubpath()
                    return p
                }
                let top = box.minY + (1 - level) * side
                // A paler back wave for depth, then the body darkening with depth.
                ctx.fill(water(1.7, 1.3), with: .color(tint.opacity(0.10)))
                ctx.fill(water(0, 1), with: .linearGradient(
                    Gradient(colors: [tint.opacity(0.30), tint.opacity(0.08)]),
                    startPoint: CGPoint(x: box.midX, y: top), endPoint: CGPoint(x: box.midX, y: box.maxY)))
                // Bubbles drifting up below the surface.
                for i in 0..<5 {
                    let f = Double(i)
                    let seed = { (k: Double) in (sin(f * 12.9898 + k * 78.233) * 43758.5453).truncatingRemainder(dividingBy: 1).magnitude }
                    let x = box.minX + side * (0.25 + 0.5 * seed(1)) + 2 * sin(t * 1.3 + f)
                    let travel = (t * (0.05 + 0.05 * seed(2)) + seed(3)).truncatingRemainder(dividingBy: 1)
                    let y = box.maxY - travel * side
                    let r = side * (0.010 + 0.008 * seed(4))
                    guard y > surface(x, 0, 1) + 4 else { continue }
                    ctx.stroke(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)),
                               with: .color(.white.opacity(0.35)), lineWidth: 0.8)
                }
                // The bright meniscus line.
                var line = Path()
                for i in 0...40 {
                    let x = box.minX + side * Double(i) / 40
                    let pt = CGPoint(x: x, y: surface(x, 0, 1))
                    i == 0 ? line.move(to: pt) : line.addLine(to: pt)
                }
                ctx.stroke(line, with: .color(.white.opacity(0.5)), lineWidth: 1.2)
            }
        }
        .onChange(of: mgdl, initial: true) { _, new in
            withAnimation(.easeInOut(duration: 1.2)) { shownLevel = Self.level(new) }
        }
        .onChange(of: readingTick) { lastReading = .now }
        .onAppear { if !reduceMotion { WristTilt.shared.start() } }
        .onDisappear { if !reduceMotion { WristTilt.shared.stop() } }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Frost and heat

/// Repeatable pseudo-random numbers, so the frost has the same shape each frame.
private struct Seeded {
    var state: UInt64
    mutating func next() -> Double {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return Double(state >> 11) / Double(1 << 53)
    }
}

/// Frost growing in from the screen edges: branching ice needles and a cold
/// rim, longer the lower you are. Melts away (animates to 0) when back in range.
struct FrostOverlay: View, Animatable {
    var strength: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isLuminanceReduced) private var dimmed
    @State private var start = Date.now

    var animatableData: Double {
        get { strength }
        set { strength = newValue }
    }

    var body: some View {
        if strength > 0.001 {
            TimelineView(.animation(minimumInterval: 1 / 6, paused: reduceMotion || dimmed)) { context in
                let t = context.date.timeIntervalSince(start)
                Canvas { ctx, size in
                    let ice = Color(red: 0.8, green: 0.93, blue: 1)
                    // A cold rim all round.
                    let rim = 10 + 26 * strength
                    for (from, to) in [(CGPoint(x: 0, y: 0), CGPoint(x: 0, y: rim)),
                                       (CGPoint(x: 0, y: size.height), CGPoint(x: 0, y: size.height - rim)),
                                       (CGPoint(x: 0, y: 0), CGPoint(x: rim, y: 0)),
                                       (CGPoint(x: size.width, y: 0), CGPoint(x: size.width - rim, y: 0))] {
                        ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(
                            Gradient(colors: [ice.opacity(0.32 * strength), .clear]), startPoint: from, endPoint: to))
                    }
                    // Ice crystals from the edges: straight needles with side
                    // branches at 60°, like frost on a window.
                    var rng = Seeded(state: 42)
                    let perimeter = 2 * (size.width + size.height)
                    let count = 64
                    for i in 0..<count {
                        let d = perimeter * (Double(i) + rng.next() * 0.9) / Double(count)
                        let (origin, inward): (CGPoint, Double) = {
                            if d < size.width { return (CGPoint(x: d, y: 0), .pi / 2) }
                            if d < size.width + size.height { return (CGPoint(x: size.width, y: d - size.width), .pi) }
                            if d < 2 * size.width + size.height {
                                return (CGPoint(x: size.width - (d - size.width - size.height), y: size.height), -.pi / 2)
                            }
                            return (CGPoint(x: 0, y: size.height - (d - 2 * size.width - size.height)), 0)
                        }()
                        let angle = inward + (rng.next() - 0.5) * 0.9
                        let length = (5 + rng.next() * 22) * strength
                        let tip = CGPoint(x: origin.x + cos(angle) * length, y: origin.y + sin(angle) * length)
                        var p = Path()
                        p.move(to: origin); p.addLine(to: tip)
                        let branches = 2 + Int(rng.next() * 3)
                        for b in 1...branches {
                            let at = Double(b) / Double(branches + 1)
                            let base = CGPoint(x: origin.x + cos(angle) * length * at, y: origin.y + sin(angle) * length * at)
                            let l = length * 0.28 * (1 - at * 0.6)
                            for side in [-1.0, 1.0] {
                                let a = angle + side * .pi / 3
                                p.move(to: base)
                                p.addLine(to: CGPoint(x: base.x + cos(a) * l, y: base.y + sin(a) * l))
                            }
                        }
                        let twinkle = reduceMotion ? 0.5 : 0.5 + 0.5 * sin(t * 1.3 + Double(i) * 1.7)
                        ctx.stroke(p, with: .color(ice.opacity((0.22 + 0.3 * strength) * (0.75 + 0.25 * twinkle))),
                                   style: StrokeStyle(lineWidth: 0.6 + rng.next() * 0.4, lineCap: .round))
                        // A glint at some tips.
                        if i % 4 == 0 {
                            let r = 1.0 + twinkle * 0.8
                            ctx.fill(Path(ellipseIn: CGRect(x: tip.x - r, y: tip.y - r, width: r * 2, height: r * 2)),
                                     with: .color(.white.opacity(0.5 * strength * twinkle)))
                        }
                    }
                }
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

/// Heat rising from the bottom: a warm glow and faint wavy lines of hot air
/// drifting up, stronger the higher you are. Cools off when back in range.
struct HeatOverlay: View, Animatable {
    var strength: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isLuminanceReduced) private var dimmed
    @State private var start = Date.now

    var animatableData: Double {
        get { strength }
        set { strength = newValue }
    }

    var body: some View {
        if strength > 0.001 {
            TimelineView(.animation(minimumInterval: 1 / 12, paused: reduceMotion || dimmed)) { context in
                let t = reduceMotion ? 0 : context.date.timeIntervalSince(start)
                Canvas { ctx, size in
                    let warm = Color(red: 1, green: 0.55, blue: 0.2)
                    let glowTop = size.height * (1 - 0.25 - 0.3 * strength)
                    ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(
                        Gradient(colors: [warm.opacity(0.4 * strength), .clear]),
                        startPoint: CGPoint(x: size.width / 2, y: size.height),
                        endPoint: CGPoint(x: size.width / 2, y: glowTop)))
                    // Wavy lines of hot air, each rising and fading out.
                    for i in 0..<7 {
                        let f = Double(i)
                        let x0 = size.width * (0.08 + 0.84 * f / 6)
                        let cycle = 3.5 + (f.truncatingRemainder(dividingBy: 3)) * 0.7
                        let progress = ((t + f * 0.9) / cycle).truncatingRemainder(dividingBy: 1)
                        let yBase = size.height * (1.05 - progress * (0.35 + 0.15 * strength))
                        var p = Path()
                        for j in 0...14 {
                            let y = yBase - Double(j) * 3
                            let x = x0 + sin(Double(j) * 0.7 + t * 3 + f) * (1.5 + 1.2 * strength)
                            j == 0 ? p.move(to: CGPoint(x: x, y: y)) : p.addLine(to: CGPoint(x: x, y: y))
                        }
                        let fade = sin(progress * .pi)
                        ctx.stroke(p, with: .color(Color(red: 1, green: 0.85, blue: 0.6).opacity(0.28 * strength * fade)),
                                   style: StrokeStyle(lineWidth: 0.8, lineCap: .round))
                    }
                }
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}
