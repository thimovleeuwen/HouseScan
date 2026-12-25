import SceneKit

/// Simple 3D shapes that are recognisable from above and from the side. The front is at +z.
enum FurnitureModel {
    static func node(for f: Furniture) -> SCNNode {
        let node = SCNNode()
        node.name = f.kind.name
        node.position = SCNVector3(f.center.x, f.bottom, f.center.y)
        node.eulerAngles.y = SCNFloat(-f.angle)
        let W = f.width, D = f.depth, H = f.height

        /// A box in metres: x and z from the middle of the item, y from its underside.
        func box(_ x0: Double, _ x1: Double, _ y0: Double, _ y1: Double, _ z0: Double, _ z1: Double, _ m: SCNMaterial, soft: Double = 0) {
            guard x1 > x0, y1 > y0, z1 > z0 else { return }
            let shape = SCNBox(width: x1 - x0, height: y1 - y0, length: z1 - z0, chamferRadius: min(soft, (x1 - x0) / 2, (y1 - y0) / 2, (z1 - z0) / 2))
            paint(shape, m)
            let part = SCNNode(geometry: shape)
            part.position = SCNVector3((x0 + x1) / 2, (y0 + y1) / 2, (z0 + z1) / 2)
            node.addChildNode(part)
        }
        func disc(_ x: Double, _ z: Double, _ w: Double, _ d: Double, _ y0: Double, _ y1: Double, _ m: SCNMaterial, top: Double = 1) {
            guard y1 > y0 else { return }
            let shape: SCNGeometry = top == 1 ? SCNCylinder(radius: 0.5, height: y1 - y0)
                : SCNCone(topRadius: 0.5 * top, bottomRadius: 0.5, height: y1 - y0)
            paint(shape, m)
            let part = SCNNode(geometry: shape)
            part.position = SCNVector3(x, (y0 + y1) / 2, z)
            part.scale = SCNVector3(w, 1, d)
            node.addChildNode(part)
        }
        func legs(to y: Double, thick: Double, inset: Double = 0.02, _ m: SCNMaterial) {
            let t = min(thick, W / 4, D / 4)
            for x in [-W / 2 + inset, W / 2 - inset - t] {
                for z in [-D / 2 + inset, D / 2 - inset - t] { box(x, x + t, 0, y, z, z + t, m) }
            }
        }
        /// Front with doors or drawers, drawn as dark seams.
        func seams(columns: Int, rows: Int, from low: Double, to high: Double) {
            let z = D / 2
            for i in 0..<columns where i > 0 {
                let x = -W / 2 + W * Double(i) / Double(columns)
                box(x - 0.004, x + 0.004, low, high, z, z + 0.004, dark)
            }
            for i in 0..<rows where i > 0 {
                let y = low + (high - low) * Double(i) / Double(rows)
                box(-W / 2, W / 2, y - 0.004, y + 0.004, z, z + 0.004, dark)
            }
        }

        switch f.kind {
        case .sofa, .cornerSofa, .armchair:
            let arm = min(0.16, W * 0.18), back = min(0.24, D * 0.3), seat = min(0.44, H * 0.55)
            box(-W / 2, W / 2, 0.05, seat - 0.1, -D / 2, D / 2, fabric, soft: 0.02)
            box(-W / 2, W / 2, 0.05, H, -D / 2, -D / 2 + back, fabric, soft: 0.06)
            box(-W / 2, -W / 2 + arm, 0.05, min(H, seat + 0.18), -D / 2, D / 2, fabric, soft: 0.05)
            box(W / 2 - arm, W / 2, 0.05, min(H, seat + 0.18), -D / 2, D / 2, fabric, soft: 0.05)
            let seats = f.kind == .armchair ? 1 : max(1, Int((W - 0.3) / 0.65)), inner = W - 2 * arm
            for i in 0..<seats {
                let x = -W / 2 + arm + inner * Double(i) / Double(seats)
                box(x + 0.005, x + inner / Double(seats) - 0.005, seat - 0.1, seat, -D / 2 + back, D / 2, cushion, soft: 0.04)
            }
        case .chair, .highChair:
            let seat = f.kind == .highChair ? H * 0.6 : min(0.46, H * 0.55)
            legs(to: seat, thick: 0.04, timber)
            box(-W / 2, W / 2, seat - 0.05, seat, -D / 2, D / 2, timber, soft: 0.015)
            box(-W / 2, W / 2, seat, H, -D / 2, -D / 2 + 0.05, timber, soft: 0.015)
        case .officeChair:
            let seat = min(0.48, H * 0.5)
            for a in stride(from: 0.0, to: .pi, by: .pi / 3) {
                let foot = SCNBox(width: min(W, D) * 0.9, height: 0.05, length: 0.05, chamferRadius: 0.01)
                paint(foot, dark)
                let part = SCNNode(geometry: foot)
                part.position.y = 0.05
                part.eulerAngles.y = SCNFloat(a)
                node.addChildNode(part)
            }
            disc(0, 0, 0.06, 0.06, 0.05, seat - 0.08, dark)
            box(-W * 0.4, W * 0.4, seat - 0.08, seat, -D * 0.38, D * 0.42, fabric, soft: 0.03)
            box(-W * 0.36, W * 0.36, seat + 0.08, H, -D * 0.46, -D * 0.46 + 0.07, fabric, soft: 0.03)
            for x in [-W * 0.46, W * 0.46 - 0.04] { box(x, x + 0.04, seat + 0.17, seat + 0.2, -D * 0.25, D * 0.2, dark) }
        case .stool:
            legs(to: H - 0.05, thick: 0.035, inset: 0.06, timber)
            disc(0, 0, W, D, H - 0.05, H, timber)
        case .bench:
            legs(to: H - 0.05, thick: 0.05, timber)
            box(-W / 2, W / 2, H - 0.05, H, -D / 2, D / 2, timber)
        case .table, .diningTable, .coffeeTable, .sideTable, .desk:
            let top = min(0.04, H / 2)
            if f.isRound == true {
                disc(0, 0, W, D, H - top, H, timber)
                disc(0, 0, 0.08, 0.08, 0.03, H - top, timber)
                disc(0, 0, W * 0.55, D * 0.55, 0, 0.03, timber)
            } else {
                box(-W / 2, W / 2, H - top, H, -D / 2, D / 2, f.kind == .desk ? pale : timber, soft: 0.01)
                legs(to: H - top, thick: 0.05, f.kind == .desk ? dark : timber)
            }
        case .bed, .crib:
            let mattress = f.kind == .crib ? H * 0.45 : min(H, 0.5)
            if f.kind == .crib {
                for x in [-W / 2, W / 2 - 0.03] { box(x, x + 0.03, 0, H, -D / 2, D / 2, timber) }
            }
            box(-W / 2, W / 2, 0.05, mattress * 0.55, -D / 2, D / 2, timber)
            box(-W / 2, W / 2, 0, max(H, mattress), -D / 2, -D / 2 + 0.05, timber)
            box(-W / 2 + 0.03, W / 2 - 0.03, mattress * 0.55, mattress, -D / 2 + 0.05, D / 2 - 0.02, linen, soft: 0.05)
            box(-W / 2 + 0.02, W / 2 - 0.02, mattress * 0.6, mattress + 0.025, -D / 2 + min(0.6, D * 0.35), D / 2, fabric, soft: 0.03)
            let pillows = W > 1.2 ? 2 : 1
            for i in 0..<pillows {
                let x = -W / 2 + W * Double(i) / Double(pillows), step = W / Double(pillows)
                box(x + step * 0.12, x + step * 0.88, mattress, mattress + 0.1, -D / 2 + 0.08, -D / 2 + min(0.48, D * 0.3), linen, soft: 0.05)
            }
        case .bookshelf:
            let t = 0.025
            box(-W / 2, W / 2, 0, H, -D / 2, -D / 2 + t, timber)
            for x in [-W / 2, W / 2 - t] { box(x, x + t, 0, H, -D / 2, D / 2, timber) }
            let shelves = max(1, Int(H / 0.35))
            for i in 0...shelves {
                let y = (H - t) * Double(i) / Double(shelves)
                box(-W / 2, W / 2, y, y + t, -D / 2, D / 2, timber)
                if i < shelves {
                    let end = W / 2 - t - W * (i % 2 == 0 ? 0.12 : 0.3)
                    box(-W / 2 + t, end, y + t, y + min(0.24, H / Double(shelves) * 0.75), -D / 2 + t, D / 2 - D * 0.2, i % 2 == 0 ? cushion : fabric)
                }
            }
        case .storage, .wardrobe, .tvUnit, .wallCabinet:
            box(-W / 2, W / 2, 0, H, -D / 2, D / 2, timber)
            seams(columns: max(1, Int((W / 0.5).rounded())), rows: 1, from: 0.02, to: H)
        case .dresser, .nightstand:
            box(-W / 2, W / 2, 0, H, -D / 2, D / 2, timber)
            seams(columns: W > 1.1 ? 2 : 1, rows: max(2, Int((H / 0.24).rounded())), from: 0, to: H)
        case .kitchenCounter:
            box(-W / 2, W / 2, 0.08, H - 0.04, -D / 2, D / 2 - 0.02, ceramic)
            box(-W / 2, W / 2, 0, 0.08, -D / 2, D / 2 - 0.07, dark)
            box(-W / 2, W / 2, H - 0.04, H, -D / 2, D / 2, stone)
        case .refrigerator:
            box(-W / 2, W / 2, 0, H, -D / 2, D / 2, ceramic, soft: 0.02)
            seams(columns: 1, rows: 3, from: 0, to: H)
        case .stove:
            box(-W / 2, W / 2, 0, H, -D / 2, D / 2, H < 0.2 ? dark : ceramic)
            box(-W * 0.46, W * 0.46, H, H + 0.006, -D * 0.44, D * 0.44, dark)
            for x in [-W * 0.23, W * 0.23] { for z in [-D * 0.21, D * 0.21] { disc(x, z, 0.17, 0.17, H + 0.006, H + 0.01, stone) } }
        case .oven, .microwave:
            box(-W / 2, W / 2, 0, H, -D / 2, D / 2, ceramic)
            box(-W * 0.42, W * 0.42, H * 0.15, H * 0.7, D / 2, D / 2 + 0.006, dark)
        case .dishwasher:
            box(-W / 2, W / 2, 0, H, -D / 2, D / 2, ceramic)
            box(-W / 2, W / 2, H * 0.86, H * 0.87, D / 2, D / 2 + 0.005, dark)
        case .washerDryer:
            box(-W / 2, W / 2, 0, H, -D / 2, D / 2, ceramic, soft: 0.02)
            let door = SCNCylinder(radius: min(W, H) * 0.3, height: 0.02)
            paint(door, dark)
            let part = SCNNode(geometry: door)
            part.position = SCNVector3(0, H * 0.48, D / 2)
            part.eulerAngles.x = .pi / 2
            node.addChildNode(part)
        case .sink:
            box(-W / 2, W / 2, max(0, H - 0.16), H, -D / 2, D / 2, ceramic, soft: 0.03)
            if H > 0.4 { disc(0, -D * 0.15, 0.16, 0.16, 0, H - 0.16, ceramic) }
            disc(0, D * 0.05, W * 0.7, D * 0.6, H, H + 0.003, stone)
        case .toilet:
            let seat = min(0.42, H * 0.6), tank = min(0.2, D * 0.35)
            box(-W / 2, W / 2, seat * 0.6, H, -D / 2, -D / 2 + tank, ceramic, soft: 0.02)
            disc(0, tank / 2 - 0.02, W * 0.6, (D - tank) * 0.7, 0, seat - 0.05, ceramic)
            disc(0, tank / 2, W, D - tank, seat - 0.05, seat, ceramic)
        case .bathtub:
            box(-W / 2, W / 2, 0, H, -D / 2, D / 2, ceramic, soft: 0.05)
            disc(0, 0, W * 0.78, D * 0.86, H, H + 0.004, water)
        case .shower:
            box(-W / 2, W / 2, 0, 0.05, -D / 2, D / 2, ceramic)
            box(-W / 2, W / 2, 0.05, H, D / 2 - 0.01, D / 2, glass)
            disc(0, -D * 0.3, 0.2, 0.2, H - 0.04, H, stone)
        case .television, .monitor:
            box(-W / 2, W / 2, 0, H, -D / 2, D / 2, dark)
        case .fireplace:
            box(-W / 2, W / 2, 0, H, -D / 2, D / 2, stone)
            box(-W * 0.3, W * 0.3, 0.05, H * 0.65, D / 2, D / 2 + 0.006, dark)
        case .stairs:
            let steps = 12
            for i in 0..<steps {
                let t = Double(i) / Double(steps), next = Double(i + 1) / Double(steps)
                if D > W {
                    box(-W / 2, W / 2, 0, H * next, D / 2 - D * next, D / 2 - D * t, timber)
                } else {
                    box(-W / 2 + W * t, -W / 2 + W * next, 0, H * next, -D / 2, D / 2, timber)
                }
            }
        case .piano:
            box(-W / 2, W / 2, 0, H, -D / 2, D * 0.1, dark)
            box(-W / 2, W / 2, min(0.6, H * 0.5), min(0.7, H * 0.6), D * 0.1, D / 2, dark)
            box(-W * 0.46, W * 0.46, min(0.7, H * 0.6), min(0.71, H * 0.61), D * 0.2, D * 0.46, linen)
        case .aquarium:
            let glassFrom = H > 0.8 ? H * 0.55 : 0
            box(-W / 2, W / 2, 0, glassFrom, -D / 2, D / 2, timber)
            box(-W / 2, W / 2, glassFrom, H, -D / 2, D / 2, water)
        case .plant:
            disc(0, 0, W * 0.6, D * 0.6, 0, min(0.3, H * 0.3), stone)
            let leaves = SCNSphere(radius: 0.5)
            paint(leaves, green)
            let part = SCNNode(geometry: leaves)
            let low = min(0.25, H * 0.25)
            part.position = SCNVector3(0, (low + H) / 2, 0)
            part.scale = SCNVector3(W, H - low, D)
            node.addChildNode(part)
        case .lamp:
            disc(0, 0, W * 0.6, D * 0.6, 0, 0.03, dark)
            disc(0, 0, 0.03, 0.03, 0.03, H * 0.85, dark)
            disc(0, 0, W, D, H * 0.82, H, linen, top: 0.6)
        case .rug:
            box(-W / 2, W / 2, 0, max(H, 0.01), -D / 2, D / 2, cushion)
        case .other:
            box(-W / 2, W / 2, 0, H, -D / 2, D / 2, timber)
        }
        return node
    }

    /// One material per surface: USDZ export crashes on a cylinder that has fewer.
    private static func paint(_ shape: SCNGeometry, _ material: SCNMaterial) {
        shape.materials = Array(repeating: material, count: max(1, shape.elementCount))
    }

    private static let timber = HouseScene.material(0.62, 0.48, 0.35)
    private static let pale = HouseScene.material(0.85, 0.8, 0.72)
    private static let fabric = HouseScene.material(0.44, 0.54, 0.62)
    private static let cushion = HouseScene.material(0.54, 0.64, 0.71)
    private static let linen = HouseScene.material(0.95, 0.94, 0.92)
    private static let ceramic = HouseScene.material(0.88, 0.89, 0.91)
    private static let stone = HouseScene.material(0.45, 0.45, 0.47)
    private static let dark = HouseScene.material(0.13, 0.14, 0.16)
    private static let green = HouseScene.material(0.3, 0.5, 0.3)
    private static let water = HouseScene.material(0.6, 0.8, 0.88)
    private static let glass = HouseScene.material(0.6, 0.8, 0.9, alpha: 0.35)
}
