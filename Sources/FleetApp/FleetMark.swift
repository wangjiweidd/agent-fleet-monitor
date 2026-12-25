import SwiftUI

/// The chosen radar identity: open orbit, center and detached satellite.
struct FleetMark: Shape {
    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radius = side * 0.36
        var orbit = Path()
        orbit.addArc(center: center, radius: radius, startAngle: .degrees(-72),
                     endAngle: .degrees(0), clockwise: true)
        var result = orbit.strokedPath(StrokeStyle(lineWidth: side * 0.14, lineCap: .round))
        let core = side * 0.25
        result.addEllipse(in: CGRect(x: center.x - core / 2, y: center.y - core / 2, width: core, height: core))
        let satellite = side * 0.13
        let point = CGPoint(x: center.x + radius * 0.72, y: center.y - radius * 0.70)
        result.addEllipse(in: CGRect(x: point.x - satellite / 2, y: point.y - satellite / 2,
                                     width: satellite, height: satellite))
        return result
    }
}
