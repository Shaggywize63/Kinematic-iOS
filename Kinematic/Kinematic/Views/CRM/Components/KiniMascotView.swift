import SwiftUI

/// The KINI robot mascot (matches the website + dashboard): a friendly red
/// robot head with a cream face, a Santa hat (festive edition; normally an antenna), blushing cheeks and a smile. Drawn
/// with a SwiftUI `Canvas` on a 100x100 virtual grid scaled to `size`, so it
/// stays crisp at any size and needs no image asset.
struct KiniMascotView: View {
    var size: CGFloat = 32

    var body: some View {
        Canvas { ctx, sz in
            let red     = Color(red: 0.816, green: 0.118, blue: 0.173)
            let ear     = Color(red: 0.745, green: 0.106, blue: 0.153)
            let cream   = Color(red: 0.961, green: 0.941, blue: 0.918)
            let ink     = Color(red: 0.039, green: 0.055, blue: 0.102)
            let blush   = Color(red: 0.957, green: 0.651, blue: 0.690)
            let speaker = Color(red: 0.690, green: 0.090, blue: 0.133)
            let s = min(sz.width, sz.height) / 100.0
            func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * s, y: y * s) }
            func rrect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> Path {
                Path(roundedRect: CGRect(x: x * s, y: y * s, width: w * s, height: h * s), cornerRadius: r * s)
            }
            func oval(_ cx: CGFloat, _ cy: CGFloat, _ rx: CGFloat, _ ry: CGFloat) -> Path {
                Path(ellipseIn: CGRect(x: (cx - rx) * s, y: (cy - ry) * s, width: rx * 2 * s, height: ry * 2 * s))
            }

            // Ears
            ctx.fill(rrect(9, 49, 11, 22, 5.5), with: .color(ear))
            ctx.fill(rrect(80, 49, 11, 22, 5.5), with: .color(ear))

            // Head + face screen
            ctx.fill(rrect(17, 31, 66, 60, 19), with: .color(red))
            ctx.fill(rrect(27, 42, 46, 38, 13), with: .color(cream))

            // Blush
            ctx.fill(oval(35.5, 66, 4.3, 3.1), with: .color(blush))
            ctx.fill(oval(64.5, 66, 4.3, 3.1), with: .color(blush))

            // Eyes (black oval + white glint)
            ctx.fill(oval(42, 57, 5.4, 6.6), with: .color(ink))
            ctx.fill(oval(58, 57, 5.4, 6.6), with: .color(ink))
            ctx.fill(oval(40, 54.6, 1.7, 1.7), with: .color(.white))
            ctx.fill(oval(56, 54.6, 1.7, 1.7), with: .color(.white))

            // Smile
            var smile = Path(); smile.move(to: P(42, 68)); smile.addQuadCurve(to: P(58, 68), control: P(50, 77))
            ctx.stroke(smile, with: .color(ink), style: StrokeStyle(lineWidth: 3.2 * s, lineCap: .round))

            // Speaker slit
            ctx.fill(rrect(41, 84, 18, 3.4, 1.7), with: .color(speaker))

            // Festive edition (Christmas / New Year 2027): a Santa hat in place of the
            // antenna; the K antenna ball becomes its pom-pom. Same 100x100 grid as the
            // website / dashboard SVG. Revert to the antenna after the season.
            let hatRed = Color(red: 0.663, green: 0.071, blue: 0.110)   // #A9121C
            let fur    = Color.white
            let furDot = Color(red: 0.929, green: 0.906, blue: 0.875)   // #EDE7DF
            var hat = Path()
            hat.move(to: P(20, 37))
            hat.addCurve(to: P(52, 13), control1: P(22, 22), control2: P(36, 14))
            hat.addCurve(to: P(76, 8), control1: P(62, 13.5), control2: P(70, 12))
            hat.addCurve(to: P(80, 37), control1: P(78, 16), control2: P(80, 24))
            hat.closeSubpath()
            ctx.fill(hat, with: .color(hatRed))
            var shine = Path(); shine.move(to: P(30, 26)); shine.addCurve(to: P(58, 15.5), control1: P(38, 19), control2: P(48, 16))
            ctx.stroke(shine, with: .color(.white.opacity(0.18)), style: StrokeStyle(lineWidth: 2.2 * s, lineCap: .round))
            ctx.fill(rrect(15, 30, 70, 11, 5.5), with: .color(fur))
            ctx.stroke(rrect(15, 30, 70, 11, 5.5), with: .color(furDot), lineWidth: 0.9 * s)
            for (x, y) in [(21.0, 35.5), (33.0, 34.0), (47.0, 36.5), (61.0, 34.0), (75.0, 36.0)] {
                ctx.fill(oval(x, y, 1.3, 1.3), with: .color(furDot))
            }
            // Pom-pom (the K ball)
            ctx.fill(oval(77, 9, 8.2, 8.2), with: .color(.white))
            ctx.stroke(oval(77, 9, 8.2, 8.2), with: .color(red), lineWidth: 3 * s)
            ctx.draw(Text(verbatim: "K").font(.system(size: 9 * s, weight: .heavy)).foregroundColor(red), at: P(77, 9.4))
        }
        .frame(width: size, height: size)
    }
}
