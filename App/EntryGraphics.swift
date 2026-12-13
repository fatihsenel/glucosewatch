import SwiftUI

// MARK: - Log entry fill

/// Under the amount when logging carbs or insulin: sugar cubes stack up for
/// carbs, a pen fills for insulin. Other kinds show nothing.
struct EntryFillView: View {
    let kind: LoggedEvent.Kind
    let amount: Double

    var body: some View {
        switch kind {
        case .meal: SugarCubes(grams: amount, color: kind.color)
        case .insulin: InsulinPen(units: amount, color: kind.color)
        default: EmptyView()
        }
    }
}

/// One cube per 10 g in rows of 10, filling from the bottom; a leftover 5 g
/// is a half cube. New cubes drop into place.
private struct SugarCubes: View {
    let grams: Double
    let color: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let perRow = 10
    var body: some View {
        let (full, half) = EntryFill.cubes(grams: grams)
        let shown = full + (half ? 1 : 0)
        GeometryReader { geo in
            let gap = 2.0
            let side = min(14, (geo.size.width - gap * Double(Self.perRow - 1)) / Double(Self.perRow))
            ZStack(alignment: .topLeading) {
                ForEach(0..<shown, id: \.self) { i in
                    let isHalf = half && i == full
                    let col = i % Self.perRow, row = i / Self.perRow
                    // Each row is centred on the cubes it holds.
                    let inRow = min(Self.perRow, shown - row * Self.perRow)
                    let x0 = (geo.size.width - side * Double(inRow) - gap * Double(inRow - 1)) / 2
                    let h = isHalf ? side / 2 : side
                    RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                        .fill(LinearGradient(colors: [.white.opacity(0.95), color.opacity(0.55)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                        .overlay(RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                            .strokeBorder(color.opacity(0.9), lineWidth: 0.8))
                        .frame(width: side, height: h)
                        .offset(x: x0 + Double(col) * (side + gap),
                                y: geo.size.height - Double(row + 1) * (side + gap) + gap + (side - h))
                        .transition(reduceMotion ? .opacity
                                    : .asymmetric(insertion: .offset(y: -10).combined(with: .opacity),
                                                  removal: .opacity))
                }
            }
        }
        .frame(height: Double(max(1, (shown + Self.perRow - 1) / Self.perRow)) * 16)
        .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.6), value: grams)
        .accessibilityHidden(true)
    }
}

/// A pen lying on its side: needle at the left, cap at the right, a fill
/// that grows with the dose and a mark every 10 units.
private struct InsulinPen: View {
    let units: Double
    let color: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let fill = EntryFill.penFill(units: units)
        HStack(spacing: 0) {
            // Needle and hub.
            Rectangle().fill(.white.opacity(0.7)).frame(width: 7, height: 1.5)
            RoundedRectangle(cornerRadius: 1.5).fill(.white.opacity(0.45)).frame(width: 4, height: 8)
            GeometryReader { geo in
                let w = geo.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.12))
                    Capsule()
                        .fill(LinearGradient(colors: [color.opacity(0.65), color],
                                             startPoint: .leading, endPoint: .trailing))
                        .frame(width: max(fill > 0 ? 8 : 0, w * fill))
                        .shadow(color: color.opacity(0.6 * fill), radius: 3)
                    // Marks every 10 units.
                    ForEach(1..<Int(EntryFill.penUnits / 10), id: \.self) { m in
                        Rectangle().fill(.white.opacity(0.4))
                            .frame(width: 1, height: 5)
                            .offset(x: w * Double(m * 10) / EntryFill.penUnits)
                    }
                    Capsule().strokeBorder(.white.opacity(0.35), lineWidth: 0.8)
                }
            }
            .frame(height: 14)
            // Cap with clip.
            ZStack(alignment: .top) {
                RoundedRectangle(cornerRadius: 3).fill(color.opacity(0.85)).frame(width: 16, height: 16)
                Rectangle().fill(.white.opacity(0.5)).frame(width: 10, height: 2).offset(y: 3)
            }
            .padding(.leading, 1)
        }
        .padding(.horizontal, 6)
        .animation(reduceMotion ? nil : .snappy, value: units)
        .accessibilityHidden(true)
    }
}

// MARK: - Target range preview

/// Above the range steppers: the last 24 h with the target band drawn in,
/// and the time in range that band would give, both moving as the limits change.
struct RangePreviewCard: View {
    let history: [GlucoseReading]
    let low: Double
    let high: Double
    let unit: GlucoseUnit
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let floor = 40.0
    private static let ceiling = 300.0

    var body: some View {
        let now = history.last?.date ?? .now
        let slots = RangePreview.readings(history, now: now)
        if let share = RangePreview.inRangeShare(slots, low: low, high: high) {
            let percent = Int((share * 100).rounded())
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("\(percent)%")
                        .scaledFont(size: 17, weight: .heavy, design: .rounded)
                        .foregroundStyle(GlucoseRange.inRange.color)
                        .contentTransition(.numericText(value: Double(percent)))
                    Text("in range, last 24 h")
                        .scaledFont(size: 10, weight: .medium)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                chart(slots, from: now.addingTimeInterval(-RangePreview.window), to: now)
                    .frame(height: 44)
            }
            .animation(reduceMotion ? nil : .snappy, value: low)
            .animation(reduceMotion ? nil : .snappy, value: high)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("With \(unit.format(low)) to \(unit.format(high)), \(percent)% of the last 24 hours was in range")
        }
    }

    private func chart(_ slots: [GlucoseReading], from: Date, to: Date) -> some View {
        ZStack {
            BandShape(low: low, high: high, floor: Self.floor, ceiling: Self.ceiling)
                .fill(GlucoseRange.inRange.color.opacity(0.22))
            BandShape(low: low, high: high, floor: Self.floor, ceiling: Self.ceiling, edgesOnly: true)
                .stroke(GlucoseRange.inRange.color.opacity(0.7), style: StrokeStyle(lineWidth: 0.8, dash: [2, 2]))
            Canvas { ctx, size in
                let span = to.timeIntervalSince(from)
                for r in slots {
                    let x = size.width * r.date.timeIntervalSince(from) / span
                    let v = min(max(r.mgdl, Self.floor), Self.ceiling)
                    let y = size.height * (1 - (v - Self.floor) / (Self.ceiling - Self.floor))
                    let color = GlucoseRange(r.mgdl, low: low, high: high).color
                    ctx.fill(Path(ellipseIn: CGRect(x: x - 1.6, y: y - 1.6, width: 3.2, height: 3.2)),
                             with: .color(color))
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(.white.opacity(0.06)))
    }
}

/// The target band across the chart; animatable so it glides between limits.
private struct BandShape: Shape {
    var low: Double
    var high: Double
    let floor: Double
    let ceiling: Double
    var edgesOnly = false

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(low, high) }
        set { low = newValue.first; high = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        func y(_ v: Double) -> CGFloat {
            rect.height * (1 - (min(max(v, floor), ceiling) - floor) / (ceiling - floor))
        }
        let top = y(high), bottom = y(low)
        var p = Path()
        if edgesOnly {
            p.move(to: CGPoint(x: 0, y: top)); p.addLine(to: CGPoint(x: rect.width, y: top))
            p.move(to: CGPoint(x: 0, y: bottom)); p.addLine(to: CGPoint(x: rect.width, y: bottom))
        } else {
            p.addRect(CGRect(x: 0, y: top, width: rect.width, height: bottom - top))
        }
        return p
    }
}
