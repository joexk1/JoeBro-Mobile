import SwiftUI

/// The dot strikes first. A short scan draws the hook from the same
/// 176 × 316 coordinate system as the JoeBro mark.
struct IntroView: View {
    @State private var start: Date?

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60)) { tick in
            let t = start.map { tick.date.timeIntervalSince($0) } ?? 0
            Canvas { context, size in
                let origin = CGPoint(x: size.width / 2 - 44, y: size.height / 2 - 79)
                let glyphs = ["·", ":", "+", "*", "#", "@"].map {
                    context.resolve(Text($0).font(.system(size: 6, weight: .bold, design: .monospaced)).foregroundStyle(JB.ink))
                }
                for row in 0..<53 {
                    let y = Double(row * 6 + 2)
                    for col in 0..<44 {
                        let x = Double(col * 4 + 2)
                        let dot = hypot(x - 144, y - 32) < 32
                        let stem = hypot(x - 144, y - min(228, max(116, y))) < 32
                        let tail = y >= 228 && abs(hypot(x - 88, y - 228) - 56) < 32
                        let cap = hypot(x - 32, y - min(228, max(204, y))) < 32
                        guard dot || stem || tail || cap else { continue }
                        let seed = (row * 73 + col * 31 + col * row) % 97
                        let delay = dot ? 0.0 : 0.12 + (y - 84) / 700 + (144 - x) / 1000
                        let amount = min(1.0, max(0.0, (t - delay - Double(seed) / 1100) * 5.5))
                        guard amount > 0 else { continue }
                        let index = min(5, Int(amount * 5) + seed % 2)
                        context.opacity = amount
                        context.draw(glyphs[index], at: CGPoint(x: origin.x + x / 2, y: origin.y + y / 2))
                    }
                }
            }
        }
        .onAppear {
            if start == nil { start = Date() }
        }
        .background(Color(uiColor: .systemBackground).ignoresSafeArea())
        .ignoresSafeArea()
    }
}
