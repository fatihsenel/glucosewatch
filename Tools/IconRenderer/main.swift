import SwiftUI
import AppKit

// Renders the app icon (1024×1024) from SwiftUI so it can be tweaked in code.
//   xcrun swiftc -parse-as-library Tools/IconRenderer/main.swift -o /tmp/icon && /tmp/icon <out.png>

let green = Color(red: 0.20, green: 0.88, blue: 0.52)
let mint = Color(red: 0.45, green: 1.0, blue: 0.80)

struct IconView: View {
    let size: CGFloat = 1024
    let value = 0.56 // where the marker sits on the dial

    var body: some View {
        let ring: CGFloat = 690
        let line: CGFloat = 74
        let radius = (ring - line) / 2
        let angle = Angle.degrees(135 + value * 270)

        ZStack {
            // Background
            RadialGradient(
                colors: [Color(red: 0.07, green: 0.30, blue: 0.20), Color(red: 0.02, green: 0.09, blue: 0.06), .black],
                center: UnitPoint(x: 0.5, y: 0.38),
                startRadius: 0,
                endRadius: 620
            )

            // Dial
            ZStack {
                Circle()
                    .trim(from: 0, to: 0.75)
                    .stroke(.white.opacity(0.10), style: StrokeStyle(lineWidth: line, lineCap: .round))
                Circle()
                    .trim(from: 0, to: value * 0.75)
                    .stroke(
                        AngularGradient(colors: [green.opacity(0.15), green, mint], center: .center,
                                        startAngle: .degrees(0), endAngle: .degrees(value * 270)),
                        style: StrokeStyle(lineWidth: line, lineCap: .round)
                    )
            }
            .rotationEffect(.degrees(135))
            .frame(width: ring, height: ring)

            // Marker
            Circle()
                .fill(.white)
                .frame(width: line + 34, height: line + 34)
                .shadow(color: mint.opacity(0.9), radius: 30)
                .offset(x: radius * cos(angle.radians), y: radius * sin(angle.radians))

            // Drop
            Image(systemName: "drop.fill")
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(height: 300)
                .foregroundStyle(LinearGradient(colors: [mint, green], startPoint: .top, endPoint: .bottom))
                .shadow(color: green.opacity(0.6), radius: 40)
                .overlay(alignment: .center) {
                    // Highlight
                    Capsule()
                        .fill(.white.opacity(0.55))
                        .frame(width: 26, height: 80)
                        .rotationEffect(.degrees(20))
                        .offset(x: -48, y: 20)
                        .blur(radius: 2)
                }
                .offset(y: 18)
        }
        .offset(y: 40) // the dial is open at the bottom; this centres it visually
        .frame(width: size, height: size)
        .background(.black)
    }
}

@main
struct Render {
    @MainActor static func main() {
        let out = CommandLine.arguments.dropFirst().first ?? "AppIcon.png"
        let renderer = ImageRenderer(content: IconView())
        renderer.scale = 1
        guard let cg = renderer.cgImage else { fatalError("render failed") }
        let rep = NSBitmapImageRep(cgImage: cg)
        // App icons must be opaque.
        rep.hasAlpha = false
        guard let png = rep.representation(using: .png, properties: [:]) else { fatalError("png failed") }
        try! png.write(to: URL(fileURLWithPath: out))
        print("Wrote \(out) \(cg.width)x\(cg.height)")
    }
}
