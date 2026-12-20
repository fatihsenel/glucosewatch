import SwiftUI
import AppKit

// Renders the app icon (1024×1024) from SwiftUI so it can be tweaked in code.
//   xcrun swiftc -parse-as-library Tools/IconRenderer/main.swift -o /tmp/icon && /tmp/icon <out.png>

let green = Color(red: 0.20, green: 0.88, blue: 0.52)
let mint = Color(red: 0.55, green: 1.0, blue: 0.82)
let lowRed = Color(red: 1.0, green: 0.30, blue: 0.36)
let highYellow = Color(red: 1.0, green: 0.80, blue: 0.25)

/// The app's dial in miniature: a track with the low, in-range and high bands
/// (as the dial draws its target band), the marker in range, and the drop.
struct IconView: View {
    let size: CGFloat = 1024
    let value = 0.52 // where the marker sits on the dial
    /// Target band on the dial, as fractions of the 270° sweep.
    let low = 0.22, high = 0.72

    var body: some View {
        let ring: CGFloat = 700
        let line: CGFloat = 84
        let radius = (ring - line) / 2
        let angle = Angle.degrees(135 + value * 270)

        ZStack {
            // Background: fills the whole circle (the watch masks the icon round).
            RadialGradient(
                colors: [Color(red: 0.06, green: 0.27, blue: 0.18), Color(red: 0.02, green: 0.08, blue: 0.05), .black],
                center: UnitPoint(x: 0.5, y: 0.46),
                startRadius: 0,
                endRadius: 600
            )

            ZStack {
                // Dial: low and high dim, in range bright.
                ZStack {
                    Circle()
                        .trim(from: 0, to: low * 0.75)
                        .stroke(lowRed.opacity(0.55), style: StrokeStyle(lineWidth: line, lineCap: .round))
                    Circle()
                        .trim(from: high * 0.75, to: 0.75)
                        .stroke(highYellow.opacity(0.45), style: StrokeStyle(lineWidth: line, lineCap: .round))
                    Circle()
                        .trim(from: low * 0.75 + 0.012, to: high * 0.75 - 0.012)
                        .stroke(
                            AngularGradient(colors: [green, mint, green], center: .center,
                                            startAngle: .degrees(low * 270), endAngle: .degrees(high * 270)),
                            style: StrokeStyle(lineWidth: line, lineCap: .butt)
                        )
                }
                .rotationEffect(.degrees(135))
                .frame(width: ring, height: ring)

                // Marker
                Circle()
                    .fill(.white)
                    .frame(width: line + 40, height: line + 40)
                    .overlay(Circle().stroke(Color(red: 0.02, green: 0.08, blue: 0.05), lineWidth: 14))
                    .shadow(color: mint.opacity(0.8), radius: 28)
                    .offset(x: radius * cos(angle.radians), y: radius * sin(angle.radians))

                // Drop: bold and flat, readable at the smallest icon size.
                // Drawn by hand: SF Symbols can't be used in app icons.
                Drop()
                    .frame(width: 236, height: 330)
                    .foregroundStyle(LinearGradient(colors: [mint, green], startPoint: .top, endPoint: .bottom))
                    .shadow(color: green.opacity(0.5), radius: 36)
                    .offset(y: 22)
            }
            .offset(y: 34) // the dial is open at the bottom; this centres it visually
        }
        .frame(width: size, height: size)
        .background(.black)
    }
}

/// A teardrop: pointed top, round bottom.
struct Drop: Shape {
    func path(in r: CGRect) -> Path {
        let w = r.width, h = r.height
        let radius = w / 2
        let centre = CGPoint(x: r.midX, y: r.maxY - radius)
        var p = Path()
        p.move(to: CGPoint(x: r.midX, y: r.minY))
        p.addCurve(to: CGPoint(x: r.maxX, y: centre.y),
                   control1: CGPoint(x: r.midX + w * 0.10, y: r.minY + h * 0.14),
                   control2: CGPoint(x: r.maxX, y: centre.y - h * 0.22))
        p.addArc(center: centre, radius: radius, startAngle: .degrees(0), endAngle: .degrees(180), clockwise: false)
        p.addCurve(to: CGPoint(x: r.midX, y: r.minY),
                   control1: CGPoint(x: r.minX, y: centre.y - h * 0.22),
                   control2: CGPoint(x: r.midX - w * 0.10, y: r.minY + h * 0.14))
        p.closeSubpath()
        return p
    }
}

@main
struct Render {
    @MainActor static func main() {
        let out = CommandLine.arguments.dropFirst().first ?? "AppIcon.png"
        let renderer = ImageRenderer(content: IconView())
        renderer.scale = 1
        guard let cg = renderer.cgImage else { fatalError("render failed") }
        // App icons must be opaque: redraw into a context with no alpha channel
        // (setting hasAlpha on the rep doesn't drop it).
        guard let ctx = CGContext(data: nil, width: cg.width, height: cg.height, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { fatalError("context failed") }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        guard let opaque = ctx.makeImage() else { fatalError("flatten failed") }
        let rep = NSBitmapImageRep(cgImage: opaque)
        guard let png = rep.representation(using: .png, properties: [:]) else { fatalError("png failed") }
        try! png.write(to: URL(fileURLWithPath: out))
        print("Wrote \(out) \(cg.width)x\(cg.height)")
    }
}
