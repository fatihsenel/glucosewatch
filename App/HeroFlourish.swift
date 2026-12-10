import SwiftUI
import CoreMotion
import WatchKit

// MARK: - Tilt glow

/// Gravity from the watch's motion sensors, smoothed, while something on screen
/// asks for it. Stops when nothing does, so it costs nothing wrist-down.
@MainActor
final class WristTilt: ObservableObject {
    static let shared = WristTilt()
    /// Roughly -1...1: x left/right, y toward/away from you.
    @Published private(set) var x = 0.0
    @Published private(set) var y = 0.0

    private let motion = CMMotionManager()
    private var users = 0
    #if DEBUG
    private var demo: Timer?
    #endif

    func start() {
        users += 1
        guard users == 1 else { return }
        #if DEBUG
        // TILT_DEMO=1 sways the glow in the simulator, which has no motion.
        if ProcessInfo.processInfo.environment["TILT_DEMO"] == "1" {
            let t0 = Date()
            demo = Timer.scheduledTimer(withTimeInterval: 1 / 20, repeats: true) { [weak self] _ in
                let t = Date().timeIntervalSince(t0)
                Task { @MainActor in
                    self?.x = sin(t * 0.9) * 0.8
                    self?.y = cos(t * 0.6) * 0.5
                }
            }
            return
        }
        #endif
        guard motion.isDeviceMotionAvailable else { return }
        motion.deviceMotionUpdateInterval = 1 / 20
        motion.startDeviceMotionUpdates(to: .main) { [weak self] data, _ in
            guard let self, let g = data?.gravity else { return }
            // Low-pass so the glow drifts rather than jitters.
            self.x += (g.x - self.x) * 0.15
            self.y += ((g.y + 0.5) - self.y) * 0.15 // a raised wrist rests near y = -0.5
        }
    }

    func stop() {
        users = max(users - 1, 0)
        guard users == 0 else { return }
        #if DEBUG
        demo?.invalidate(); demo = nil
        #endif
        motion.stopDeviceMotionUpdates()
    }
}

/// A soft pool of the range colour that drifts as you tilt your wrist, for a
/// little depth behind the hero. Still when Reduce Motion is on.
struct TiltGlow: View {
    let tint: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase
    @ObservedObject private var tilt = WristTilt.shared
    @State private var running = false

    var body: some View {
        let dx = reduceMotion ? 0 : min(max(tilt.x, -1), 1)
        let dy = reduceMotion ? 0 : min(max(tilt.y, -1), 1)
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            ZStack {
                RadialGradient(colors: [tint.opacity(0.32), .clear],
                               center: .center, startRadius: 0, endRadius: w * 0.55)
                    .frame(width: w * 1.2, height: w * 1.2)
                    .position(x: w * (0.5 + dx * 0.3), y: h * (0.3 + dy * 0.18))
                // A fainter, opposite counterpart: parallax between two layers.
                RadialGradient(colors: [.white.opacity(0.06), .clear],
                               center: .center, startRadius: 0, endRadius: w * 0.35)
                    .frame(width: w * 0.8, height: w * 0.8)
                    .position(x: w * (0.5 - dx * 0.2), y: h * (0.62 - dy * 0.12))
            }
        }
        .allowsHitTesting(false)
        .onAppear(perform: begin)
        .onDisappear(perform: end)
        .onChange(of: reduceMotion) { _, _ in end(); begin() }
        .onChange(of: phase) { _, p in p == .active ? begin() : end() }
    }

    private func begin() {
        guard !running, !reduceMotion, phase == .active else { return }
        running = true
        WristTilt.shared.start()
    }

    private func end() {
        guard running else { return }
        running = false
        WristTilt.shared.stop()
    }
}

// MARK: - Back in range

/// A ring of light that blooms out of the dial when the reading gets back
/// into range, coloured by where it came from fading into the in-range colour.
struct BackInRangeGlow: View {
    let trigger: Int
    let from: Color
    var lineWidth: CGFloat = 9

    private struct Bloom {
        var scale = 1.0
        var opacity = 0.0
        var blend = 0.0
    }

    var body: some View {
        Circle()
            .stroke(.clear, lineWidth: 1)
            .keyframeAnimator(initialValue: Bloom(), trigger: trigger) { _, b in
                ZStack {
                    Circle()
                        .stroke(from.opacity(1 - b.blend), lineWidth: lineWidth + 4)
                    Circle()
                        .stroke(GlucoseRange.inRange.color.opacity(b.blend), lineWidth: lineWidth + 4)
                }
                .blur(radius: 5)
                .scaleEffect(b.scale)
                .opacity(b.opacity)
            } keyframes: { _ in
                KeyframeTrack(\.opacity) {
                    LinearKeyframe(0.95, duration: 0.25)
                    LinearKeyframe(0.95, duration: 0.6)
                    CubicKeyframe(0, duration: 1.1)
                }
                KeyframeTrack(\.scale) {
                    CubicKeyframe(1.0, duration: 0.25)
                    CubicKeyframe(1.12, duration: 1.7)
                }
                KeyframeTrack(\.blend) {
                    LinearKeyframe(0, duration: 0.2)
                    CubicKeyframe(1, duration: 0.7)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Remembers which readings already got their glow, so relaunching or coming
/// back to the page doesn't replay it.
enum BackInRangeMoment {
    private static let key = "backInRangeShown"

    /// The range left behind, once per reading; nil when there's nothing to mark.
    static func due(_ snapshot: GlucoseSnapshot, timeline: [GlucoseReading], now: Date = .now) -> GlucoseRange? {
        #if DEBUG
        // BACK_DEMO=1 marks the current reading as just back from a high.
        if ProcessInfo.processInfo.environment["BACK_DEMO"] == "1" { return .high }
        #endif
        // Only fresh news: not a reading from a while ago seen on opening the app.
        guard now.timeIntervalSince(snapshot.current.date) < 6 * 60 else { return nil }
        let shown = UserDefaults.standard.double(forKey: key)
        guard snapshot.current.date.timeIntervalSince1970 > shown,
              let left = BackInRange.cameBack(current: snapshot.current, timeline: timeline,
                                              low: snapshot.targetLow, high: snapshot.targetHigh)
        else { return nil }
        UserDefaults.standard.set(snapshot.current.date.timeIntervalSince1970, forKey: key)
        return left
    }
}
