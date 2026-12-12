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
                // Scale only: fading a whole card needs an offscreen pass per
                // frame, which dropped frames while scrolling.
                view.scaleEffect(1 - abs(phase.value) * 0.08, anchor: phase.value < 0 ? .bottom : .top)
            }
        }
    }
}

// MARK: - Rising tide while treating a low

/// Water inside the dial that rises as the reading climbs back from where it
/// was when the low was treated, full at the low limit. A slow wave runs on
/// its surface; still with Reduce Motion or a dimmed screen.
struct LowTide: View {
    /// 0 at the treated value, 1 at the low limit.
    let level: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isLuminanceReduced) private var dimmed

    static func level(_ treatment: LowTreatment.Active, timeline: [GlucoseReading], snapshot: GlucoseSnapshot) -> Double? {
        #if DEBUG
        // TIDE_DEMO=0.6: a fixed level, for screenshots.
        if let demo = Double(ProcessInfo.processInfo.environment["TIDE_DEMO"] ?? "") { return demo }
        #endif
        return LowTreatment.recovery(startedAt: treatment.startedAt, readings: timeline,
                                     current: snapshot.current.mgdl, low: snapshot.targetLow)
    }

    var body: some View {
        let back = level >= 1
        let color = back ? GlucoseRange.inRange.color : GlucoseRange.low.color
        // Always a little water, so the tide reads as such right after treating.
        let shown = 0.08 + min(max(level, 0), 1) * 0.84
        TimelineView(.animation(minimumInterval: 1 / 15, paused: reduceMotion || dimmed)) { context in
            let phase = reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate * 1.6
            ZStack {
                TideSurface(level: shown, phase: phase + 1.4, amplitude: 2.5)
                    .fill(color.opacity(0.14))
                TideSurface(level: shown, phase: phase, amplitude: 3)
                    .fill(LinearGradient(colors: [color.opacity(0.45), color.opacity(0.15)],
                                         startPoint: .top, endPoint: .bottom))
                // A light line on the surface, so the level reads on a page of the same colour.
                // Only the wave shows: the shape's other edges fall outside the circle.
                TideSurface(level: shown, phase: phase, amplitude: 3)
                    .stroke(.white.opacity(0.4), lineWidth: 1.2)
            }
        }
        .clipShape(Circle())
        .animation(.easeInOut(duration: 1.2), value: shown)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The water: everything below a gently waving line at `level` of the height.
private struct TideSurface: Shape {
    var level: Double
    let phase: Double
    let amplitude: CGFloat

    var animatableData: Double {
        get { level }
        set { level = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        let box = CGRect(x: rect.midX - side / 2, y: rect.midY - side / 2, width: side, height: side)
        let y = box.maxY - CGFloat(level) * box.height
        var p = Path()
        p.move(to: CGPoint(x: box.minX, y: box.maxY))
        for i in 0...24 {
            let x = box.minX + box.width * CGFloat(i) / 24
            let wave = sin(Double(i) / 24 * 2 * .pi * 1.5 + phase)
            p.addLine(to: CGPoint(x: x, y: y + amplitude * CGFloat(wave)))
        }
        p.addLine(to: CGPoint(x: box.maxX, y: box.maxY))
        p.closeSubpath()
        return p
    }
}

// MARK: - Loading

/// The main page's shape, faded, with a streak of light passing over it,
/// until the first readings arrive.
struct LoadingHero: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var sweep = 0

    var body: some View {
        let fill = Color.white.opacity(0.12)
        VStack(spacing: 10) {
            HStack(spacing: 6) {
                Capsule().fill(fill).frame(width: 52, height: 12)
                Capsule().fill(fill).frame(width: 40, height: 12)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            ZStack {
                Circle()
                    .trim(from: 0, to: 0.75)
                    .stroke(fill, style: StrokeStyle(lineWidth: 9, lineCap: .round))
                    .rotationEffect(.degrees(135))
                VStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 8).fill(fill).frame(width: 62, height: 34)
                    Capsule().fill(fill).frame(width: 34, height: 7)
                }
            }
            .padding(.horizontal, 18)
            .aspectRatio(1, contentMode: .fit)
            Capsule().fill(fill).frame(width: 96, height: 9)
        }
        .padding(.top, 8)
        .shimmerSweep(trigger: sweep, duration: 1.1, width: 0.25)
        .task(id: reduceMotion) {
            guard !reduceMotion else { return }
            while !Task.isCancelled {
                sweep += 1
                try? await Task.sleep(for: .seconds(1.6))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading readings")
    }
}

// MARK: - Edge glow on fast changes

/// A soft glow along the bottom edge while falling fast (in the low colour)
/// or the top edge while rising fast (in the high colour), so a quick change
/// shows before the number is read. Breathes slowly; steady with Reduce
/// Motion or a dimmed screen.
struct EdgeGlow: View {
    let trend: Trend
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isLuminanceReduced) private var dimmed

    var body: some View {
        let falling = trend == .fallingFast
        if falling || trend == .risingFast {
            let color = falling ? GlucoseRange.low.color : GlucoseRange.high.color
            let glow = LinearGradient(colors: [color.opacity(0.75), color.opacity(0.25), .clear],
                                      startPoint: falling ? .bottom : .top, endPoint: falling ? .top : .bottom)
            GeometryReader { geo in
                glow
                    .frame(height: geo.size.height * 0.38)
                    .frame(maxHeight: .infinity, alignment: falling ? .bottom : .top)
            }
            .phaseAnimator(reduceMotion || dimmed ? [0.7] : [0.45, 1.0]) { view, strength in
                view.opacity(strength)
            } animation: { _ in .easeInOut(duration: 1.4) }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

// MARK: - Glucose weather

/// A weather symbol with a little life: the sun turns slowly, clouds drift.
struct WeatherSymbol: View {
    let weather: DayWeather
    var size: CGFloat = 30
    var animated = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let image = Image(systemName: weather.symbol)
            .symbolRenderingMode(.multicolor)
            .font(.system(size: size))
        if !animated || reduceMotion || weather == .unknown {
            image
        } else if weather == .sunny {
            image.phaseAnimator([0.0, 1.0]) { view, p in
                view.rotationEffect(.degrees(p * 30))
            } animation: { _ in .linear(duration: 6) }
        } else {
            image.phaseAnimator([-1.0, 1.0]) { view, p in
                view.offset(x: p * size * 0.06, y: -abs(p) * size * 0.03)
            } animation: { _ in .easeInOut(duration: 2.2) }
        }
    }
}

/// Today as weather, large, with the six days before it as a forecast-style row.
struct WeatherCard: View {
    @EnvironmentObject private var store: GlucoseStore
    @Environment(\.statsVisible) private var visible

    var body: some View {
        if let snapshot = store.snapshot {
            let low = snapshot.targetLow, high = snapshot.targetHigh
            let days = WeekMosaic.days(store.timeline, now: .now, low: low, high: high)
            let today = DayWeather.of(days.last?.slots ?? [], low: low, high: high)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 4) {
                    Image(systemName: "cloud.sun.fill").symbolRenderingMode(.multicolor)
                    Text("Glucose weather").scaledFont(size: 13, weight: .bold, design: .rounded)
                        .lineLimit(1)
                }
                HStack(spacing: 8) {
                    WeatherSymbol(weather: today, size: 34, animated: visible)
                        .frame(width: 46, height: 40)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(today.title)
                            .scaledFont(size: 15, weight: .bold, design: .rounded)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        Text(today.caption)
                            .scaledFont(size: 10)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                HStack(spacing: 0) {
                    ForEach(days.dropLast(), id: \.start) { day in
                        VStack(spacing: 2) {
                            WeatherSymbol(weather: DayWeather.of(day.slots, low: low, high: high), size: 13, animated: false)
                                .frame(height: 16)
                            Text(day.start.formatted(.dateTime.weekday(.narrow)))
                                .scaledFont(size: 8, weight: .semibold, design: .rounded)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 12).fill(.white.opacity(0.08)))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Glucose weather today: \(today.title). \(today.caption)")
            .accessibilityValue(days.dropLast().map {
                "\($0.start.formatted(.dateTime.weekday(.wide))) \(DayWeather.of($0.slots, low: low, high: high).title)"
            }.joined(separator: ", "))
        }
    }
}

// MARK: - Week spiral

/// The last 7 days as a spiral, one turn per day, today outermost, midnight
/// at the top. A spike at the same hour each day lines up into a streak.
struct SpiralCard: View {
    @EnvironmentObject private var store: GlucoseStore
    @Environment(\.statsVisible) private var visible
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drawn = 0.0

    var body: some View {
        if let snapshot = store.snapshot {
            let low = snapshot.targetLow, high = snapshot.targetHigh
            let days = WeekMosaic.days(store.timeline, now: .now, low: low, high: high)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Image(systemName: "hurricane").foregroundStyle(.cyan)
                    Text("Week spiral").scaledFont(size: 13, weight: .bold, design: .rounded)
                        .lineLimit(1)
                }
                SpiralChart(days: days, low: low, high: high, drawn: drawn)
                    .aspectRatio(1, contentMode: .fit)
                    .frame(maxWidth: 150)
                    .frame(maxWidth: .infinity)
                Text("Each turn is a day, today outside, midnight at the top.")
                    .scaledFont(size: 9)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 12).fill(.white.opacity(0.08)))
            .playWhenSeen(pageVisible: visible, threshold: 0.5) {
                guard !reduceMotion else { drawn = 1; return }
                drawn = 0
                withAnimation(.easeOut(duration: 1.6)) { drawn = 1 }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Week spiral")
            .accessibilityValue(days.compactMap { day in
                day.inRange.map { "\(day.start.formatted(.dateTime.weekday(.wide))) \(Int(($0 * 100).rounded())) percent in range" }
            }.joined(separator: ", "))
        }
    }
}

private struct SpiralChart: View, Animatable {
    let days: [WeekMosaic.Day]
    let low: Double
    let high: Double
    /// Share of the spiral drawn so far, from the centre out.
    var drawn: Double

    var animatableData: Double {
        get { drawn }
        set { drawn = newValue }
    }

    var body: some View {
        Canvas { gc, size in
            let side = min(size.width, size.height)
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let radius = side / 2 - 10
            let count = days.count
            // Faint guide turns, so empty stretches still read as days.
            for d in 0..<count {
                var guide = Path()
                for i in 0...48 {
                    let p = WeekSpiral.point(day: d, fraction: Double(i) / 48, days: count, center: center, radius: radius)
                    i == 0 ? guide.move(to: p) : guide.addLine(to: p)
                }
                gc.stroke(guide, with: .color(.white.opacity(0.07)), lineWidth: 1)
            }
            // The readings, coloured by range, up to the drawn share.
            let limit = drawn * Double(count)
            let calendar = Calendar.current
            for (d, day) in days.enumerated() {
                var last: (point: CGPoint, date: Date)?
                for slot in day.slots {
                    let fraction = slot.date.timeIntervalSince(calendar.startOfDay(for: day.start)) / 86_400
                    guard Double(d) + fraction <= limit else { break }
                    let p = WeekSpiral.point(day: d, fraction: fraction, days: count, center: center, radius: radius)
                    if let prev = last, slot.date.timeIntervalSince(prev.date) <= 30 * 60 {
                        var seg = Path()
                        seg.move(to: prev.point)
                        seg.addLine(to: p)
                        gc.stroke(seg, with: .color(GlucoseRange(slot.mgdl, low: low, high: high).color),
                                  style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    }
                    last = (p, slot.date)
                }
                // The newest reading as a white dot at the spiral's end.
                if d == count - 1, let end = last, limit >= Double(count) - 1 {
                    gc.fill(Path(ellipseIn: CGRect(x: end.point.x - 3, y: end.point.y - 3, width: 6, height: 6)),
                            with: .color(.white))
                }
            }
            // Hours around the outside.
            for (hour, label) in [(0, "0"), (6, "6"), (12, "12"), (18, "18")] {
                let a = -Double.pi / 2 + Double(hour) / 24 * 2 * .pi
                let r = side / 2 - 4
                gc.draw(Text(label).font(.system(size: 8, weight: .semibold, design: .rounded))
                            .foregroundColor(.white.opacity(0.5)),
                        at: CGPoint(x: center.x + r * cos(a), y: center.y + r * sin(a)))
            }
        }
    }
}

// MARK: - Page carousel

/// Pages tip back and shrink a little as they're swiped away, like cards on a
/// carousel. Off with Reduce Motion.
struct PageCarousel: ViewModifier {
    /// Where a page's top sits when it is at rest, in global space: the
    /// paging container's top. Measured by the parent;
    /// until it is known the effect stays off so pages never rest distorted.
    var rest: CGFloat?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        if reduceMotion || rest == nil {
            content
        } else {
            let rest = rest ?? 0
            content.visualEffect { view, proxy in
                let height = max(proxy.size.height, 1)
                let raw = (proxy.frame(in: .global).minY - rest) / height
                // Ignore sub-point jitter so a page at rest is exactly flat.
                let shift = abs(raw) < 0.01 ? 0 : min(max(raw, -1), 1)
                return view
                    .scaleEffect(1 - abs(shift) * 0.12)
                    .rotation3DEffect(.degrees(shift * -22), axis: (x: 1, y: 0, z: 0), perspective: 0.6)
                    .opacity(1 - abs(shift) * 0.5)
            }
        }
    }
}
