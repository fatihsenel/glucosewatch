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
            .map { L("\($0.name) \(Int((stats.share($0) * 100).rounded())) percent") }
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
        share > 0 && share < 0.01 ? L("<1%") : L("\(Int((share * 100).rounded()))%")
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
            .cardSurface()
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
            .cardSurface()
            .playWhenSeen(pageVisible: visible, threshold: 0.5) {
                guard !reduceMotion else { drawn = 1; return }
                drawn = 0
                withAnimation(.easeOut(duration: 1.6)) { drawn = 1 }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Week spiral")
            .accessibilityValue(days.compactMap { day in
                day.inRange.map { L("\(day.start.formatted(.dateTime.weekday(.wide))) \(Int(($0 * 100).rounded())) percent in range") }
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

// MARK: - New-reading ripple

private struct RippleFrame {
    var scale = 0.35
    var opacity = 0.0
}

/// One ring of light spreading from the middle of the dial out past its edge
/// when a new reading arrives. Invisible at rest; one-shot per trigger.
struct ReadingRipple: View {
    let trigger: Int
    let tint: Color
    /// Lets the needle settle on the new value first.
    var delay: Double = 0.45

    var body: some View {
        Circle()
            .stroke(tint, lineWidth: 2.5)
            .keyframeAnimator(initialValue: RippleFrame(), trigger: trigger) { ring, f in
                ring.scaleEffect(f.scale).opacity(f.opacity)
            } keyframes: { _ in
                KeyframeTrack(\.opacity) {
                    LinearKeyframe(0, duration: delay)
                    LinearKeyframe(0.85, duration: 0.08)
                    CubicKeyframe(0, duration: 1.1)
                }
                KeyframeTrack(\.scale) {
                    LinearKeyframe(0.35, duration: delay)
                    CubicKeyframe(1.08, duration: 1.18)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

// MARK: - In-range streak

/// How long the reading has stayed in range without a break, as a ring that
/// fills over 8 hours and glows brighter the longer it runs.
struct RangeRunCard: View {
    @EnvironmentObject private var store: GlucoseStore
    @Environment(\.statsVisible) private var visible
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The ring is full at this length.
    static let fullRing: TimeInterval = 8 * 3600
    @State private var shown = false

    var body: some View {
        if let snapshot = store.snapshot {
            let now = Date.now
            let low = snapshot.targetLow, high = snapshot.targetHigh
            let run = InRangeRun.current(store.timeline, low: low, high: high, now: now)
            let best = InRangeRun.bestToday(store.timeline, low: low, high: high, now: now)
            let week = InRangeRun.bestThisWeek(store.timeline, low: low, high: high, now: now)
            let bestDay = InRangeRun.bestDay(store.goalDays, now: now)
            let record = InRangeRecord.load()
            let isRecord = Self.isRecord(record, now: now)
            let length = run?.length ?? 0
            let fill = min(length / Self.fullRing, 1)
            let green = GlucoseRange.inRange.color
            HStack(spacing: 10) {
                ZStack {
                    Circle().stroke(.white.opacity(0.12), lineWidth: 6)
                    Circle()
                        .trim(from: 0, to: shown ? max(fill, 0.001) : 0.001)
                        .stroke(AngularGradient(colors: [green.opacity(0.5), green], center: .center,
                                                startAngle: .degrees(0), endAngle: .degrees(360 * max(fill, 0.05))),
                                style: StrokeStyle(lineWidth: 6, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        // Brighter the longer it runs.
                        .shadow(color: green.opacity(0.25 + 0.6 * fill), radius: 2 + 5 * fill)
                        .opacity(run == nil ? 0 : 1)
                    Image(systemName: run == nil ? "pause.fill" : "checkmark")
                        .scaledFont(size: 15, weight: .heavy, design: .rounded)
                        .foregroundStyle(run == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(green.gradient))
                }
                .frame(width: 46, height: 46)
                .padding(3)

                VStack(alignment: .leading, spacing: 1) {
                    if isRecord {
                        Label(L("New record") + (record.map { " · " + InRangeRun.format($0.length) } ?? ""),
                              systemImage: "trophy.fill")
                            .scaledFont(size: 10, weight: .bold, design: .rounded)
                            .foregroundStyle(.yellow)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    } else {
                        Text("In range, no break")
                            .scaledFont(size: 10, weight: .semibold, design: .rounded)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    if run != nil {
                        Text(InRangeRun.format(length))
                            .scaledFont(size: 20, weight: .heavy, design: .rounded)
                            .monospacedDigit()
                            .foregroundStyle(green.gradient)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    } else {
                        Text(snapshot.isStale(at: now) ? "Paused" : "Out of range")
                            .scaledFont(size: 15, weight: .bold, design: .rounded)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    Text(best > length + 60 ? "Best today \(InRangeRun.format(best))"
                         : run != nil ? "Today's best so far" : "No stretch yet today")
                        .scaledFont(size: 9)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    if let week, week.length > max(best, length) + 60 {
                        Text("Week best \(InRangeRun.format(week.length)) · \(week.end.formatted(.dateTime.weekday(.abbreviated)))")
                            .scaledFont(size: 9)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    if let bestDay {
                        Text("Best day \(bestDay.date.formatted(.dateTime.weekday(.abbreviated))) · \(bestDay.percent)% in range")
                            .scaledFont(size: 9)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    if let record, !isRecord, record.length >= InRangeRecord.minimum,
                       record.length > (week?.length ?? 0) + 60 {
                        Text("Record \(InRangeRun.format(record.length))")
                            .scaledFont(size: 9)
                            .foregroundStyle(.yellow.opacity(0.8))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(8)
            .cardSurface()
            .playWhenSeen(pageVisible: visible) {
                guard !shown else { return }
                if reduceMotion { shown = true } else { withAnimation(.easeOut(duration: 1.1)) { shown = true } }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("In range without a break")
            .accessibilityValue(Self.spoken(run: run, length: length, best: best, week: week, bestDay: bestDay, isRecord: isRecord))
        }
    }
}

extension RangeRunCard {
    static func isRecord(_ record: InRangeRecord?, now: Date) -> Bool {
        #if DEBUG
        // Screenshots: RECORD_DEMO=1 shows the new-record state.
        if ProcessInfo.processInfo.environment["RECORD_DEMO"] == "1" { return true }
        #endif
        return record?.isNew(now: now) == true
    }

    static func spoken(run: InRangeRun.Run?, length: TimeInterval, best: TimeInterval, week: InRangeRun.Run?,
                       bestDay: (date: Date, percent: Int)?, isRecord: Bool) -> String {
        var parts: [String] = []
        if isRecord { parts.append(L("New record")) }
        let bestText = L("best today \(InRangeRun.format(best))")
        if run != nil {
            parts.append(InRangeRun.format(length))
            if best > length + 60 { parts.append(bestText) }
        } else {
            parts.append(L("not now"))
            if best > 0 { parts.append(bestText) }
        }
        if let week { parts.append(L("week best \(InRangeRun.format(week.length))")) }
        if let bestDay {
            parts.append(L("best day \(bestDay.date.formatted(.dateTime.weekday(.wide))) \(bestDay.percent) percent"))
        }
        return parts.joined(separator: ", ")
    }
}

// MARK: - Sensor life

/// Colour for the sensor's remaining life: green, orange in the last day,
/// red in the last hours.
enum SensorLife {
    static let lastHours: TimeInterval = 6 * 3600

    static func color(_ status: SensorInfo.Status) -> Color {
        switch status {
        case .warmingUp: return .yellow
        case .active(let left): return left < lastHours ? .red : left < 86_400 ? .orange : .green
        case .expired: return .red
        }
    }

    /// "9d", "14h", "38m": the largest unit only, for the ring's centre.
    static func short(_ interval: TimeInterval) -> String {
        let minutes = max(0, Int(interval / 60))
        if minutes >= 1440 { return L("\(minutes / 1440)d") }
        if minutes >= 60 { return L("\(minutes / 60)h") }
        return L("\(minutes)m")
    }
}

/// The sensor's whole life as a ring with one segment per day: days left
/// lit, days used dim, today's segment partly lit.
struct SensorLifeCard: View {
    let sensor: SensorInfo
    let now: Date

    var body: some View {
        let status = sensor.status(at: now)
        let color = SensorLife.color(status)
        let total = Double(sensor.lifetimeDays) * 86_400
        let (center, caption, line1, line2): (String, String, String, String) = {
            switch status {
            case .warmingUp(let left):
                return (SensorLife.short(left), "warm-up", L("Warming up"),
                        L("Ready \(sensor.warmupEnds.formatted(date: .omitted, time: .shortened))"))
            case .active(let left):
                let day = min(Int(now.timeIntervalSince(sensor.activated) / 86_400) + 1, sensor.lifetimeDays)
                return (SensorLife.short(left), L("left"), L("Day \(day) of \(sensor.lifetimeDays)"),
                        L("Ends \(sensor.expires.formatted(.dateTime.weekday(.abbreviated).hour().minute()))"))
            case .expired:
                return ("0", L("left"), L("Sensor ended"), L("Replace it to keep readings coming"))
            }
        }()
        let left: Double = {
            switch status {
            case .warmingUp: return 1
            case .active(let l): return l / total
            case .expired: return 0
            }
        }()
        HStack(spacing: RingsCard.narrow ? 7 : 10) {
            ZStack {
                SensorDays(days: sensor.lifetimeDays, left: left, color: color)
                VStack(spacing: -2) {
                    Text(center)
                        .scaledFont(size: RingsCard.narrow ? 15 : 18, weight: .heavy, design: .rounded)
                        .foregroundStyle(color.gradient)
                        .minimumScaleFactor(0.6)
                        .lineLimit(1)
                    Text(caption)
                        .scaledFont(size: 8, weight: .semibold, design: .rounded)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 10)
            }
            // Smaller on 40/41 mm, so "Day 10 of 14" keeps one line beside it.
            .frame(width: RingsCard.narrow ? 50 : 64, height: RingsCard.narrow ? 50 : 64)

            VStack(alignment: .leading, spacing: 2) {
                Text(line1)
                    .scaledFont(size: 14, weight: .bold, design: .rounded)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text(line2)
                    .scaledFont(size: 10)
                    .foregroundStyle(color == .green ? AnyShapeStyle(.secondary) : AnyShapeStyle(color))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(RingsCard.narrow ? 8 : 10)
        .cardSurface(cornerRadius: 14, opacity: 0.08)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Sensor life")
        .accessibilityValue("\(line1). \(line2)")
    }
}

private struct SensorDays: View {
    let days: Int
    /// Share of the life still left, 0…1.
    let left: Double
    let color: Color

    var body: some View {
        Canvas { ctx, size in
            let n = max(days, 1)
            let line: CGFloat = 6
            let r = min(size.width, size.height) / 2 - line / 2 - 1
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            let gap = 0.018 // of a turn between segments
            let used = 1 - left
            func arc(_ from: Double, _ to: Double) -> Path {
                var p = Path()
                p.addArc(center: c, radius: r, startAngle: .degrees(-90 + from * 360),
                         endAngle: .degrees(-90 + to * 360), clockwise: false)
                return p
            }
            let style = StrokeStyle(lineWidth: line, lineCap: .butt)
            for i in 0..<n {
                let a = Double(i) / Double(n) + gap / 2
                let b = Double(i + 1) / Double(n) - gap / 2
                ctx.stroke(arc(a, b), with: .color(.white.opacity(0.13)), style: style)
                // Used time fills from the start; what's left stays lit.
                let from = max(a, used)
                if from < b {
                    ctx.stroke(arc(from, b), with: .color(color), style: style)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Low treatment history

/// Stats card: lows treated over the last 7 days as dots per day, with the
/// carbs usually taken and how long getting back above the low limit took.
/// Only for people who have used Treat low.
struct LowHistoryCard: View {
    @EnvironmentObject private var store: GlucoseStore
    @Environment(\.statsVisible) private var visible
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    var body: some View {
        if let snapshot = store.snapshot,
           let summary = LowHistory.summary(events: store.events, readings: store.timeline, low: snapshot.targetLow) {
            let red = GlucoseRange.low.color
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Text("Lows treated · 7 days")
                        .scaledFont(size: 10, weight: .semibold, design: .rounded)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").scaledFont(size: 10, weight: .bold)
                }
                .foregroundStyle(.secondary)
                HStack(alignment: .bottom, spacing: 10) {
                    dots(summary.perDay, color: red)
                        .frame(width: 60, height: 42)
                    Text(summary.count == 0 ? "None" : "\(summary.count)")
                        .scaledFont(size: 24, weight: .heavy, design: .rounded)
                        .foregroundStyle(summary.count == 0 ? AnyShapeStyle(GlucoseRange.inRange.color.gradient)
                                                            : AnyShapeStyle(red.gradient))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Spacer(minLength: 0)
                }
                if let detail = detail(summary) {
                    Text(detail)
                        .scaledFont(size: 10)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(8)
            .cardSurface()
            .playWhenSeen(pageVisible: visible) {
                guard !shown else { return }
                if reduceMotion { shown = true } else { withAnimation(.spring(response: 0.5, dampingFraction: 0.7)) { shown = true } }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Lows treated in the last 7 days")
            .accessibilityValue(summary.count == 0 ? L("none") : "\(summary.count)" + (detail(summary).map { ", \($0)" } ?? ""))
        }
    }

    /// "Usually 15 g · back in ~12 min", from what's known.
    private func detail(_ s: LowHistory.Summary) -> String? {
        guard s.count > 0 else { return nil }
        var parts: [String] = []
        if let carbs = s.typicalCarbs { parts.append(L("Usually \(Int(carbs.rounded())) g")) }
        if let rec = s.typicalRecovery {
            parts.append(parts.isEmpty ? L("Back in ~\(max(1, Int((rec / 60).rounded()))) min") : L("back in ~\(max(1, Int((rec / 60).rounded()))) min"))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// One column per day, today on the right: a dot per treatment, stacked
    /// from the bottom (four at most, then a plus), on a faint baseline.
    private func dots(_ perDay: [Int], color: Color) -> some View {
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(Array(perDay.enumerated()), id: \.offset) { day, count in
                VStack(spacing: 2) {
                    Spacer(minLength: 0)
                    if count > 4 {
                        Image(systemName: "plus")
                            .font(.system(size: 5, weight: .black))
                            .foregroundStyle(color)
                    }
                    ForEach(0..<min(count, 4), id: \.self) { i in
                        Circle().fill(color.gradient)
                            .frame(width: 6, height: 6)
                            .scaleEffect(shown ? 1 : 0.01)
                            .animation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.55)
                                .delay(Double(day) * 0.05 + Double(i) * 0.04), value: shown)
                    }
                    Capsule()
                        .fill(day == perDay.count - 1 ? Color.white.opacity(0.6) : Color.white.opacity(0.18))
                        .frame(height: 2)
                }
                .frame(maxWidth: .infinity)
            }
        }
    }
}

// MARK: - Draw-in

extension View {
    /// Reveals a chart's plot from left to right as `progress` goes 0 → 1.
    /// The mask reaches past the plot, so the end dot and its glow aren't clipped.
    func drawIn(_ progress: CGFloat) -> some View {
        mask(alignment: .topLeading) {
            GeometryReader { geo in
                Rectangle()
                    .frame(width: (geo.size.width + 40) * progress, height: geo.size.height + 80)
                    .offset(x: -10, y: -40)
            }
        }
    }
}

/// Drives a draw-in each time a page comes on screen; skipped with Reduce Motion.
struct DrawInTrigger: ViewModifier {
    @Binding var progress: CGFloat
    @Environment(\.pageVisible) private var visible
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.task(id: visible) {
            guard visible, !reduceMotion else {
                // Off screen it waits empty, so the next visit draws in again.
                progress = reduceMotion ? 1 : 0
                return
            }
            guard progress < 1 else { return }
            try? await Task.sleep(for: .milliseconds(60))
            withAnimation(.easeOut(duration: 0.9)) { progress = 1 }
        }
    }
}
