import SwiftUI

/// Plan symbols: every item seen from above, its front at the local +y side.
struct FurnitureDrawing {
    let item: Furniture
    let viewport: PlanViewport
    let style: PlanStyle

    func draw(in context: GraphicsContext) {
        let isSelected = item.id == style.selectedFurniture
        let isDoubtful = style.showHints && item.isUnsure == true
        let tint = isSelected ? Color.accentColor : isDoubtful ? .orange : style.faint
        let outline = GraphicsContext.Shading.color(tint.opacity(isSelected || isDoubtful ? 1 : 0.9))
        let shape = item.isRound == true || [.plant, .lamp].contains(item.kind) ? ellipse(0, 0, 1, 1) : outlineShape
        if item.kind != .wallCabinet {
            // Paper first, so that a table hides the part of a chair that is pushed under it.
            context.fill(shape, with: .color(style.paper))
            context.fill(shape, with: .color(tint.opacity(isSelected ? 0.3 : 0.1)))
        }
        let isDashed = isDoubtful || [.wallCabinet, .rug].contains(item.kind)
        context.stroke(shape, with: outline, style: StrokeStyle(lineWidth: isSelected ? 1.6 : 0.8, dash: isDashed ? [4, 3] : []))
        context.stroke(details, with: outline, lineWidth: 0.6)
    }

    /// The name, if there is room for it. Without a name an unsure item still gets its question mark.
    /// `taken` holds the labels that are already there.
    func label(in context: GraphicsContext, avoiding taken: inout [CGRect]) {
        guard item.kind != .wallCabinet else { return }
        let size = min(12, max(4.5, viewport.scale * 0.13))
        let bounds = outlineShape.boundingRect
        let doubt = style.showHints && item.isUnsure == true
        let color = doubt ? Color.orange : style.ink.opacity(0.75)
        for text in [item.kind.name + (doubt ? "?" : ""), doubt ? "?" : ""] where !text.isEmpty {
            let resolved = context.resolve(Text(text).font(.system(size: size, weight: .medium)).foregroundStyle(color))
            let needed = resolved.measure(in: CGSize(width: 500, height: 100))
            if needed.width <= bounds.width + 2, needed.height <= bounds.height + 2 {
                let place = CGRect(x: bounds.midX - needed.width / 2, y: bounds.midY - needed.height / 2, width: needed.width, height: needed.height)
                guard !taken.contains(where: { $0.intersects(place) }) else { continue }
                taken.append(place)
                context.fill(Path(roundedRect: place.insetBy(dx: -1, dy: 0), cornerRadius: 2), with: .color(style.paper.opacity(0.8)))
                context.draw(resolved, in: place)
                return
            }
        }
    }

    // MARK: Shapes, in fractions of the item from -0.5 to 0.5

    private func at(_ x: Double, _ y: Double) -> CGPoint {
        viewport.point(Point(x: x * item.width, y: y * item.depth).rotated(by: item.angle) + item.center)
    }
    private func box(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) -> Path {
        Path { p in
            p.addLines([at(x0, y0), at(x1, y0), at(x1, y1), at(x0, y1)])
            p.closeSubpath()
        }
    }
    private func line(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) -> Path { Path { $0.addLines([at(x0, y0), at(x1, y1)]) } }
    private func ellipse(_ x: Double, _ y: Double, _ w: Double, _ d: Double) -> Path {
        Path { p in
            p.addLines((0..<28).map { i in
                let a = Double(i) / 28 * 2 * .pi
                return at(x + w / 2 * cos(a), y + d / 2 * sin(a))
            })
            p.closeSubpath()
        }
    }
    /// A length in metres as a fraction of the width or depth.
    private func w(_ metres: Double, max limit: Double = 0.3) -> Double { min(limit, metres / max(item.width, 0.01)) }
    private func d(_ metres: Double, max limit: Double = 0.4) -> Double { min(limit, metres / max(item.depth, 0.01)) }

    private var outlineShape: Path { box(-0.5, -0.5, 0.5, 0.5) }

    private var details: Path {
        var path = Path()
        func add(_ parts: Path...) { parts.forEach { path.addPath($0) } }
        switch item.kind {
        case .sofa, .cornerSofa:
            let arm = w(0.16, max: 0.2), back = -0.5 + d(0.22)
            add(line(-0.5, back, 0.5, back), line(-0.5 + arm, back, -0.5 + arm, 0.5), line(0.5 - arm, back, 0.5 - arm, 0.5))
            let seats = max(1, Int((item.width - 0.3) / 0.65))
            for i in 0..<seats where i > 0 {
                let x = -0.5 + arm + (1 - 2 * arm) * Double(i) / Double(seats)
                add(line(x, back, x, 0.5))
            }
        case .armchair:
            let arm = w(0.13), back = -0.5 + d(0.18)
            add(line(-0.5, back, 0.5, back), line(-0.5 + arm, back, -0.5 + arm, 0.5), line(0.5 - arm, back, 0.5 - arm, 0.5))
        case .chair, .highChair:
            add(line(-0.5, -0.5 + d(0.08), 0.5, -0.5 + d(0.08)))
        case .officeChair:
            add(line(-0.5, -0.5 + d(0.08), 0.5, -0.5 + d(0.08)), ellipse(0, 0.06, 0.6, 0.6))
        case .stool:
            add(ellipse(0, 0, 0.8, 0.8))
        case .bed, .crib:
            // The head end is the back; a very wide "bed" was measured sideways.
            let pillow = d(0.4, max: 0.25), count = item.width > 1.2 ? 2 : 1
            for i in 0..<count {
                let x = -0.5 + Double(i) / Double(count), step = 1 / Double(count)
                add(box(x + 0.12 * step, -0.46, x + 0.88 * step, -0.46 + pillow))
            }
            add(line(-0.5, -0.42 + pillow, 0.5, -0.42 + pillow))
        case .wardrobe:
            add(line(-0.5, 0, 0.5, 0))
            for i in 1..<9 { add(line(-0.5 + Double(i) / 9, -0.3, -0.5 + Double(i) / 9, 0.3)) }
        case .bookshelf:
            let n = max(2, Int(item.width / 0.12))
            for i in 1..<n { add(line(-0.5 + Double(i) / Double(n), -0.5, -0.5 + Double(i) / Double(n), 0.2)) }
            add(line(-0.5, 0.2, 0.5, 0.2))
        case .storage, .dresser, .nightstand, .tvUnit:
            add(line(-0.5, 0.5 - d(0.05), 0.5, 0.5 - d(0.05)))
            if item.width > 0.7 { add(line(0, 0.5 - d(0.05), 0, 0.5)) }
        case .wallCabinet:
            add(line(-0.5, -0.5, 0.5, 0.5), line(-0.5, 0.5, 0.5, -0.5))
        case .kitchenCounter:
            add(line(-0.5, 0.5 - d(0.04), 0.5, 0.5 - d(0.04)))
        case .desk:
            add(box(-w(0.3), -0.5 + d(0.08), w(0.3), -0.5 + d(0.13)))
        case .stove:
            for x in [-0.23, 0.23] { for y in [-0.21, 0.23] { add(ellipse(x, y, 0.32, 0.32)) } }
        case .oven, .microwave:
            add(box(-0.38, -0.3, 0.38, 0.3))
        case .refrigerator:
            add(line(-0.5, 0.5 - d(0.06), 0.5, 0.5 - d(0.06)), line(-0.5, -0.5, 0.5, 0.5 - d(0.06)))
        case .washerDryer:
            add(ellipse(0, 0, 0.7, 0.7))
        case .dishwasher:
            add(line(-0.5, 0.35, 0.5, 0.35), line(-0.5, -0.5, 0.5, 0.35))
        case .sink:
            add(ellipse(0, 0.05, 0.74, 0.66), ellipse(0, -0.38, 0.08, 0.1))
        case .toilet:
            add(line(-0.5, -0.5 + d(0.18), 0.5, -0.5 + d(0.18)), ellipse(0, 0.14, 0.8, 0.66))
        case .bathtub:
            add(ellipse(0, 0, 0.8, 0.88))
        case .shower:
            add(line(-0.5, -0.5, 0.5, 0.5), line(-0.5, 0.5, 0.5, -0.5), ellipse(0, 0, 0.12, 0.12))
        case .fireplace:
            add(box(-0.3, -0.1, 0.3, 0.5))
        case .stairs:
            let alongDepth = item.depth > item.width
            let steps = max(3, Int(item.longSide / 0.25))
            for i in 1..<steps {
                let t = Double(i) / Double(steps) - 0.5
                add(alongDepth ? line(-0.5, t, 0.5, t) : line(t, -0.5, t, 0.5))
            }
        case .piano:
            add(line(-0.5, 0.2, 0.5, 0.2))
            for i in 1..<14 { add(line(-0.5 + Double(i) / 14, 0.2, -0.5 + Double(i) / 14, 0.5)) }
        case .plant:
            for i in 0..<6 { let a = Double(i) * .pi / 3; add(line(0, 0, 0.42 * cos(a), 0.42 * sin(a))) }
        case .lamp:
            add(ellipse(0, 0, 0.3, 0.3))
        case .aquarium:
            add(box(-0.44, -0.38, 0.44, 0.38))
        case .table, .diningTable, .coffeeTable, .sideTable, .bench, .television, .monitor, .rug, .other:
            break
        }
        return path
    }
}

extension Furniture {
    /// Low things first: a chair slides under a table, and a TV stands on its unit.
    static func drawingOrder(_ a: Furniture, _ b: Furniture) -> Bool {
        func layer(_ f: Furniture) -> Double { f.kind == .rug ? -1 : [.chair, .officeChair, .stool, .highChair, .bench].contains(f.kind) ? 0 : 1 + f.top }
        return layer(a) < layer(b)
    }
}

enum FurnitureSummary {
    /// For example "Sofa, 3 × Chair".
    static func text(for items: [Furniture]) -> String {
        let counts = Dictionary(grouping: items, by: \.kind).mapValues(\.count)
        return Furniture.Kind.allCases.compactMap { kind in
            counts[kind].map { $0 == 1 ? kind.name : "\($0) × \(kind.name)" }
        }.joined(separator: ", ")
    }
}
