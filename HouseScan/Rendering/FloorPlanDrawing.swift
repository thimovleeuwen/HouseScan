import SwiftUI

struct PlanStyle {
    var ink = Color.primary
    var faint = Color.secondary
    var paper = Color(white: 1)
    var showFurniture = true
    var showDimensions = false
    var selectedRoom: UUID?
    var selectedFurniture: UUID?
    var selectedDoor: UUID?
    /// Marks items the app isn't sure about. Off in exports.
    var showHints = false

    static let print = PlanStyle(ink: .black, faint: Color(white: 0.45), paper: .white, showDimensions: true)
}

/// Maps metres on the plan to points on the screen or page.
struct PlanViewport {
    var scale: Double
    var origin: CGPoint

    func point(_ p: Point) -> CGPoint { CGPoint(x: origin.x + p.x * scale, y: origin.y + p.y * scale) }
    func plan(_ p: CGPoint) -> Point { Point(x: (p.x - origin.x) / scale, y: (p.y - origin.y) / scale) }

    static func fitting(_ bounds: Bounds, in size: CGSize, margin: Double) -> PlanViewport {
        let scale = max(1, min((size.width - 2 * margin) / max(bounds.width, 0.5),
                               (size.height - 2 * margin) / max(bounds.height, 0.5)))
        return centered(on: bounds.center, scale: scale, in: size)
    }

    static func centered(on center: Point, scale: Double, in size: CGSize) -> PlanViewport {
        PlanViewport(scale: scale, origin: CGPoint(x: size.width / 2 - center.x * scale, y: size.height / 2 - center.y * scale))
    }
}

/// Draws one level. Used for the screen, the PDF and the image export alike.
struct FloorPlanDrawing {
    let rooms: [Room]
    let strips: [WallStrip]
    let openings: [Surface]

    init(rooms: [Room]) {
        self.rooms = rooms
        strips = WallBuilder.strips(for: rooms)
        openings = WallBuilder.uniqueOpenings(in: rooms)
    }

    var bounds: Bounds? {
        Bounds(rooms.flatMap(\.floor) + strips.flatMap { $0.quad(from: 0, to: $0.length) })
    }

    func draw(in context: GraphicsContext, viewport v: PlanViewport, style: PlanStyle) {
        for room in rooms {
            let selected = room.id == style.selectedRoom
            let fill = selected ? Color.accentColor.opacity(0.25)
                : room.needsPlacement ? Color.orange.opacity(0.15) : style.ink.opacity(0.05)
            context.fill(path(room.floor, v), with: .color(fill))
        }
        let furniture = rooms.flatMap(\.furniture).sorted(by: Furniture.drawingOrder)
            .map { FurnitureDrawing(item: $0, viewport: v, style: style) }
        if style.showFurniture {
            for item in furniture { item.draw(in: context) }
        }
        for strip in strips { draw(strip, context, v, style) }
        for opening in openings { draw(opening, context, v, style) }
        var labels = rooms.map { label($0, context, v, style) }
        if style.showFurniture {
            // The largest first: "Dining table" matters more than the chair under it.
            for item in furniture.sorted(by: { $0.item.width * $0.item.depth > $1.item.width * $1.item.depth }) {
                item.label(in: context, avoiding: &labels)
            }
        }
        if style.showDimensions {
            for room in rooms { dimensions(room, context, v, style) }
        }
    }

    private func path(_ points: [Point], _ v: PlanViewport, closed: Bool = true) -> Path {
        Path { p in
            p.addLines(points.map(v.point))
            if closed { p.closeSubpath() }
        }
    }

    private func draw(_ strip: WallStrip, _ context: GraphicsContext, _ v: PlanViewport, _ style: PlanStyle) {
        var t = -strip.extendStart
        var solids: [(Double, Double)] = []
        for hole in strip.holes.sorted(by: { $0.from < $1.from }) {
            if hole.from > t { solids.append((t, hole.from)) }
            t = max(t, hole.to)
        }
        let end = strip.length + strip.extendEnd
        if end > t { solids.append((t, end)) }
        for (a, b) in solids {
            let shape = path(strip.quad(from: a, to: b), v)
            context.fill(shape, with: .color(style.ink))
            // A hairline closes the seam between the two halves of a shared wall.
            context.stroke(shape, with: .color(style.ink), lineWidth: 0.5)
        }
        for hole in strip.holes where hole.kind == .window {
            context.stroke(path(strip.quad(from: hole.from, to: hole.to), v), with: .color(style.ink), lineWidth: 0.8)
        }
    }

    private func draw(_ s: Surface, _ context: GraphicsContext, _ v: PlanViewport, _ style: PlanStyle) {
        guard let leaf = leaf(of: s) else { return }
        let isSelected = s.id == style.selectedDoor
        context.stroke(path(leaf.arc, v, closed: false), with: .color(isSelected ? .accentColor : style.faint), lineWidth: isSelected ? 1.5 : 0.7)
        context.stroke(path([leaf.hinge, leaf.arc[leaf.arc.count - 1]], v, closed: false),
                       with: .color(isSelected ? .accentColor : style.ink), lineWidth: isSelected ? 3 : 1.5)
    }

    private func leaf(of s: Surface) -> DoorLeaf? {
        guard s.kind == .door, let room = rooms.first(where: { $0.surfaces.contains { $0.id == s.id } }) else { return nil }
        return DoorLeaf(s, in: room)
    }

    /// The door whose opening is near a point.
    func door(near point: Point, within distance: Double) -> UUID? {
        func gap(_ s: Surface) -> Double {
            let t = min(s.length, max(0, (point - s.start).dot(s.direction)))
            return point.distance(to: s.start + s.direction * t)
        }
        return openings.filter { $0.kind == .door && gap($0) <= distance }.min { gap($0) < gap($1) }?.id
    }

    /// The door that swings over a point.
    func door(sweeping point: Point) -> UUID? {
        openings.first { s in leaf(of: s).map { Polygon.contains([$0.hinge] + $0.arc, point) } ?? false }?.id
    }

    private func label(_ room: Room, _ context: GraphicsContext, _ v: PlanViewport, _ style: PlanStyle) -> CGRect {
        let size = min(15, max(6, v.scale * 0.24))
        var spot = room.center
        let first = Polygon.triangulate(room.floor).prefix(3).map { room.floor[$0] }
        if !Polygon.contains(room.floor, spot), !first.isEmpty {
            spot = first.reduce(.zero, +) * (1 / Double(first.count))
        }
        let middle = v.point(spot)
        let name = context.resolve(Text(room.name).font(.system(size: size, weight: .semibold)).foregroundStyle(style.ink))
        context.draw(name, at: CGPoint(x: middle.x, y: middle.y - size * 0.6))
        context.draw(Text(Format.area(room.area)).font(.system(size: size * 0.85)).foregroundStyle(style.faint),
                     at: CGPoint(x: middle.x, y: middle.y + size * 0.6))
        let width = max(name.measure(in: CGSize(width: 1000, height: 100)).width, size * 4)
        return CGRect(x: middle.x - width / 2, y: middle.y - size * 1.2, width: width, height: size * 2.4)
    }

    private func dimensions(_ room: Room, _ context: GraphicsContext, _ v: PlanViewport, _ style: PlanStyle) {
        let size = min(11, max(5, v.scale * 0.15))
        for strip in strips where strip.roomID == room.id && strip.length > 0.6 {
            var turn = atan2(strip.direction.y, strip.direction.x)
            if turn > .pi / 2 - 0.01 { turn -= .pi }
            if turn <= -.pi / 2 - 0.01 { turn += .pi }
            let at = v.point((strip.start + strip.end) * 0.5 - strip.outward * (size * 0.9 / v.scale))
            var turned = context
            turned.translateBy(x: at.x, y: at.y)
            turned.rotate(by: .radians(turn))
            turned.draw(Text(Format.length(strip.length)).font(.system(size: size)).foregroundStyle(style.faint), at: .zero)
        }
    }
}

enum Format {
    static func area(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(1))) + " m²" }
    static func length(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(2))) + " m" }
}
