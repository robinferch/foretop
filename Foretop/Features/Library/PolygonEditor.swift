import SwiftUI

/// Draws and edits an area on a camera picture. Points are 0...1.
struct PolygonEditor: View {
    @Binding var points: [CGPoint]
    let aspect: Double
    var color: Color = .starboard
    var others: [(points: [CGPoint], color: Color)] = []
    var isEditable = true
    let background: AnyView
    @State private var dragged: Int?

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack {
                background
                Canvas { context, size in
                    for other in others {
                        let path = Self.path(other.points, size)
                        context.fill(path, with: .color(other.color.opacity(0.12)))
                        context.stroke(path, with: .color(other.color.opacity(0.7)), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                    }
                    let path = Self.path(points, size)
                    context.fill(path, with: .color(color.opacity(0.28)))
                    context.stroke(path, with: .color(color), lineWidth: 2.5)
                }
                if isEditable {
                    ForEach(points.indices, id: \.self) { index in
                        Circle().fill(.white).overlay { Circle().strokeBorder(color, lineWidth: 4) }
                            .frame(width: dragged == index ? 26 : 18, height: dragged == index ? 26 : 18)
                            .shadow(radius: 2)
                            .position(x: points[index].x * size.width, y: points[index].y * size.height)
                            .allowsHitTesting(false)
                            .accessibilityElement()
                            .accessibilityLabel("Point \(index + 1)")
                            .accessibilityAction(named: "Remove") { points.remove(at: index) }
                    }
                }
            }
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                if dragged == nil {
                    dragged = nearest(value.startLocation, size) ?? insert(value.startLocation, size)
                }
                if let dragged, points.indices.contains(dragged) { points[dragged] = unit(value.location, size) }
            }.onEnded { _ in dragged = nil }, isEnabled: isEditable)
        }
        .aspectRatio(aspect, contentMode: .fit)
        .clipShape(.rect(cornerRadius: 14))
        .sensoryFeedback(.selection, trigger: dragged)
    }

    private func unit(_ point: CGPoint, _ size: CGSize) -> CGPoint {
        CGPoint(x: min(max(point.x / size.width, 0), 1), y: min(max(point.y / size.height, 0), 1))
    }

    private func nearest(_ point: CGPoint, _ size: CGSize) -> Int? {
        points.indices.map { ($0, hypot(points[$0].x * size.width - point.x, points[$0].y * size.height - point.y)) }
            .filter { $0.1 < 30 }.min { $0.1 < $1.1 }?.0
    }

    /// Adds a point on the closest edge, so the outline never crosses itself by surprise.
    private func insert(_ location: CGPoint, _ size: CGSize) -> Int {
        let point = unit(location, size)
        guard points.count > 2 else {
            points.append(point)
            return points.count - 1
        }
        let distances = points.indices.map { index in Self.distance(point, points[index], points[(index + 1) % points.count]) }
        let index = distances.indices.min { distances[$0] < distances[$1] }! + 1
        points.insert(point, at: index)
        return index
    }

    static func distance(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> Double {
        let dx = b.x - a.x, dy = b.y - a.y
        let length = dx * dx + dy * dy
        let t = length == 0 ? 0 : min(max(((p.x - a.x) * dx + (p.y - a.y) * dy) / length, 0), 1)
        return hypot(p.x - a.x - t * dx, p.y - a.y - t * dy)
    }

    static func path(_ points: [CGPoint], _ size: CGSize) -> Path {
        Path { path in
            guard let first = points.first else { return }
            path.move(to: CGPoint(x: first.x * size.width, y: first.y * size.height))
            for point in points.dropFirst() { path.addLine(to: CGPoint(x: point.x * size.width, y: point.y * size.height)) }
            if points.count > 2 { path.closeSubpath() }
        }
    }

    /// Reads Frigate's "x,y,x,y" text, which is either relative or in detect pixels.
    static func parse(_ text: String, size: CGSize) -> [CGPoint] {
        let numbers = text.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        guard numbers.count >= 2 else { return [] }
        let isPixels = numbers.contains { $0 > 1 }
        return stride(from: 0, to: numbers.count - 1, by: 2).map {
            CGPoint(x: isPixels ? numbers[$0] / size.width : numbers[$0], y: isPixels ? numbers[$0 + 1] / size.height : numbers[$0 + 1])
        }
    }

    static func text(_ points: [CGPoint]) -> String {
        points.flatMap { [$0.x, $0.y] }.map { String((Double($0) * 1000).rounded() / 1000) }.joined(separator: ",")
    }
}
