import SwiftUI

extension Color {
    static let ocean = Color(red: 0.115, green: 0.371, blue: 0.936)
    static let sky = Color(red: 0.23, green: 0.69, blue: 1)
}

struct BrandMark: View {
    var body: some View {
        Canvas { context, size in
            let unit = size.width / 100
            context.scaleBy(x: unit, y: unit)
            let tile = Path(roundedRect: CGRect(x: 0, y: 0, width: 100, height: 100),
                            cornerRadius: 23, style: .continuous)
            context.fill(tile, with: .linearGradient(Gradient(colors: [
                Color(red: 0.20, green: 0.70, blue: 1),
                Color(red: 0.07, green: 0.38, blue: 0.97),
                Color(red: 0.15, green: 0.22, blue: 0.85)
            ]), startPoint: CGPoint(x: 18, y: 0), endPoint: CGPoint(x: 72, y: 96)))
            context.stroke(tile, with: .color(.white.opacity(0.25)), lineWidth: 1.4)
            var play = Path()
            play.move(to: CGPoint(x: 36, y: 24))
            play.addQuadCurve(to: CGPoint(x: 45, y: 19), control: CGPoint(x: 36, y: 15))
            play.addLine(to: CGPoint(x: 70, y: 34))
            play.addQuadCurve(to: CGPoint(x: 70, y: 45), control: CGPoint(x: 80, y: 39.5))
            play.addLine(to: CGPoint(x: 45, y: 60))
            play.addQuadCurve(to: CGPoint(x: 36, y: 55), control: CGPoint(x: 36, y: 65))
            play.closeSubpath()
            context.fill(play, with: .color(.white))
            var chevron = Path()
            chevron.move(to: CGPoint(x: 23, y: 62))
            chevron.addLine(to: CGPoint(x: 44.5, y: 75))
            chevron.addQuadCurve(to: CGPoint(x: 55.5, y: 75), control: CGPoint(x: 50, y: 78.5))
            chevron.addLine(to: CGPoint(x: 77, y: 62))
            context.stroke(chevron, with: .linearGradient(Gradient(colors: [
                Color(red: 0.43, green: 1, blue: 0.99), .white
            ]), startPoint: CGPoint(x: 23, y: 62), endPoint: CGPoint(x: 79, y: 77)),
            style: StrokeStyle(lineWidth: 10.5, lineCap: .round, lineJoin: .round))
        }.aspectRatio(1, contentMode: .fit)
    }
}
