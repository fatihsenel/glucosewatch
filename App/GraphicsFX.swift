import SwiftUI

// MARK: - Moving hero background

/// Pools of the range colour that drift slowly behind the hero, on a mesh
/// gradient. Still when Reduce Motion is on or the screen is dimmed; nothing
/// before watchOS 11, where the plain gradient above it carries the colour.
struct HeroMesh: View {
    let tint: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isLuminanceReduced) private var dimmed

    var body: some View {
        if #available(watchOS 11, *) {
            TimelineView(.animation(minimumInterval: 1 / 8, paused: reduceMotion || dimmed)) { context in
                let t = reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate
                MeshGradient(width: 3, height: 3, points: Self.points(t), colors: colors)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    private var colors: [Color] {
        let none = tint.opacity(0)
        return [none, tint.opacity(0.32), none,
                tint.opacity(0.24), none, tint.opacity(0.16),
                none, tint.opacity(0.18), none]
    }

    /// Corners stay put; the edge midpoints slide along their edge and the
    /// centre wanders, each on its own slow period so it never visibly loops.
    static func points(_ t: Double) -> [SIMD2<Float>] {
        func s(_ rate: Double, _ amount: Double) -> Float { Float(0.5 + amount * sin(t * rate)) }
        func c(_ rate: Double, _ amount: Double) -> Float { Float(0.5 + amount * cos(t * rate)) }
        return [[0, 0], [s(0.13, 0.22), 0], [1, 0],
                [0, s(0.11, 0.18)], [s(0.17, 0.2), c(0.19, 0.18)], [1, c(0.12, 0.18)],
                [0, 1], [c(0.15, 0.22), 1], [1, 1]]
    }
}

// MARK: - Shimmer

extension View {
    /// Sweeps a streak of light across the view, only where it's drawn, each
    /// time `trigger` changes.
    func shimmerSweep(trigger: Int, delay: Double = 0, duration: Double = 0.9, width: Double = 0.18) -> some View {
        modifier(ShimmerSweep(trigger: trigger, delay: delay, duration: duration, width: width))
    }
}

private struct ShimmerSweep: ViewModifier {
    let trigger: Int
    let delay: Double
    let duration: Double
    let width: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        if reduceMotion {
            content
        } else {
            content.keyframeAnimator(initialValue: 0.0, trigger: trigger) { view, progress in
                view.overlay {
                    if progress > 0 && progress < 1 {
                        GeometryReader { geo in
                            let w = CGFloat(width)
                            let at = -w + (1 + 2 * w) * progress
                            // Dimmer while the streak's centre is still off the edge.
                            let off = at < 0 ? -at : at > 1 ? at - 1 : 0
                            let peak = 0.75 * max(0, 1 - off / w)
                            LinearGradient(stops: [.init(color: .white.opacity(0), location: max(at - w, 0)),
                                                   .init(color: .white.opacity(peak), location: min(max(at, 0), 1)),
                                                   .init(color: .white.opacity(0), location: min(at + w, 1))],
                                           startPoint: .topLeading, endPoint: .bottomTrailing)
                                .frame(width: geo.size.width, height: geo.size.height)
                        }
                        .mask(view)
                        .blendMode(.plusLighter)
                        .allowsHitTesting(false)
                    }
                }
            } keyframes: { _ in
                MoveKeyframe(0)
                LinearKeyframe(0, duration: max(delay, 0.01))
                CubicKeyframe(1, duration: duration)
            }
        }
    }
}

// MARK: - Flow along the dial

/// Small dots that stream from the marker along the dial in the direction the
/// reading is moving: quicker and further when it's changing fast, none when
/// it's steady. Still images (Reduce Motion, dimmed screen) show nothing.
struct DialFlow: View {
    let mgdl: Double
    let trend: Trend
    let lineWidth: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isLuminanceReduced) private var dimmed

    private var direction: Double {
        switch trend {
        case .rising, .risingFast: return 1
        case .falling, .fallingFast: return -1
        default: return 0
        }
    }

    var body: some View {
        if direction != 0 && !reduceMotion && !dimmed {
            let fast = trend == .risingFast || trend == .fallingFast
            let value = min(max((mgdl - 40) / 260, 0), 1)
            TimelineView(.animation(minimumInterval: 1 / 24)) { context in
                Canvas { gc, size in
                    let side = min(size.width, size.height)
                    let radius = (side - lineWidth) / 2
                    let center = CGPoint(x: size.width / 2, y: size.height / 2)
                    let t = context.date.timeIntervalSinceReferenceDate
                    let speed = fast ? 0.85 : 0.45
                    let span = fast ? 48.0 : 30.0
                    let count = fast ? 5 : 4
                    for i in 0..<count {
                        let phase = (t * speed + Double(i) / Double(count)).truncatingRemainder(dividingBy: 1)
                        let degrees = value * 270 + direction * (7 + phase * span)
                        guard degrees >= 0, degrees <= 270 else { continue }
                        let a = (135 + degrees) * .pi / 180
                        let p = CGPoint(x: center.x + radius * cos(a), y: center.y + radius * sin(a))
                        let d = max(lineWidth * 0.5, 3) * (1 - phase * 0.5)
                        let alpha = sin(phase * .pi) * 0.9
                        gc.fill(Path(ellipseIn: CGRect(x: p.x - d / 2, y: p.y - d / 2, width: d, height: d)),
                                with: .color(.white.opacity(alpha)))
                    }
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

// MARK: - Time-in-range donut

/// Time in each band as a ring, in range centred at the top, lows to the left
/// and highs to the right, with the in-range share in the middle. Draws in
/// each time the Stats page comes into view.
struct RangeDonut: View {
    let stats: GlucoseStats
    var lineWidth: CGFloat = 9
    @Environment(\.statsVisible) private var visible
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drawn = 0.0

    private struct Segment: Identifiable {
        let band: RangeBand
        let from: Double
        let to: Double
        var id: String { band.name }
    }

    private var segments: [Segment] {
        let bands = RangeBand.allCases.filter { stats.share($0) > 0 }
        let gap = bands.count > 1 ? 0.012 : 0
        var at = 0.0
        return bands.map { band in
            let share = stats.share(band)
            defer { at += share }
            // A sliver keeps a visible dot rather than vanishing into the gap.
            let inset = min(gap / 2, max(share / 2 - 0.004, 0))
            return Segment(band: band, from: at + inset, to: at + share - inset)
        }
    }

    /// Turns the ring so the middle of the in-range segment sits at the top.
    private var turn: Double {
        let before = RangeBand.allCases.prefix { $0 != .inRange }.reduce(0) { $0 + stats.share($1) }
        return -90 - (before + stats.share(.inRange) / 2) * 360
    }

    var body: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.08), lineWidth: lineWidth)
            ZStack {
                ForEach(segments) { s in
                    Circle()
                        .trim(from: s.from, to: s.to)
                        .stroke(s.band.color.gradient, style: StrokeStyle(lineWidth: lineWidth, lineCap: .butt))
                }
            }
            .mask { Circle().trim(from: 0, to: drawn).stroke(lineWidth: lineWidth + 2) }
            .rotationEffect(.degrees(turn))
            VStack(spacing: -2) {
                CountUpPercent(value: Int((stats.share(.inRange) * 100).rounded()))
                    .scaledFont(size: 19, weight: .heavy, design: .rounded)
                    .foregroundStyle(GlucoseRange.inRange.color.gradient)
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                Text("in range")
                    .scaledFont(size: 8, weight: .semibold)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .padding(lineWidth + 3)
        }
        .playWhenSeen(pageVisible: visible) { draw() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Time in ranges")
        .accessibilityValue(RangeBand.allCases.filter { stats.share($0) > 0 }
            .map { "\($0.name) \(Int((stats.share($0) * 100).rounded())) percent" }
            .joined(separator: ", "))
    }

    private func draw() {
        guard !reduceMotion else { drawn = 1; return }
        drawn = 0
        withAnimation(.easeOut(duration: 0.9).delay(0.1)) { drawn = 1 }
    }
}

/// The bands top to bottom, very high first, each with its share.
struct DonutLegend: View {
    let stats: GlucoseStats

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(RangeBand.allCases.reversed(), id: \.self) { band in
                HStack(spacing: 4) {
                    Circle().fill(band.color).frame(width: 6, height: 6)
                    Text(band.name)
                        .foregroundStyle(band == .inRange ? .primary : .secondary)
                        .fixedSize()
                    Spacer(minLength: 2)
                    Text(percent(stats.share(band)))
                        .monospacedDigit()
                        .fixedSize()
                        .foregroundStyle(band == .inRange ? GlucoseRange.inRange.color : .secondary)
                }
                .scaledFont(size: 10, weight: band == .inRange ? .bold : .medium)
                .lineLimit(1)
            }
        }
        .accessibilityHidden(true)
    }

    private func percent(_ share: Double) -> String {
        share > 0 && share < 0.01 ? "<1%" : "\(Int((share * 100).rounded()))%"
    }
}

// MARK: - Card depth while scrolling

/// Cards ease back as they leave the top or bottom edge and come forward as
/// they settle in view. Off with Reduce Motion.
struct CardDepth: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        if reduceMotion {
            content
        } else {
            content.scrollTransition(.interactive, axis: .vertical) { view, phase in
                let v = abs(phase.value)
                return view
                    .scaleEffect(1 - v * 0.1, anchor: phase.value < 0 ? .bottom : .top)
                    .opacity(1 - v * 0.5)
            }
        }
    }
}
