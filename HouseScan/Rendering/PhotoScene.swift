import ImageIO
import SceneKit

/// Shows a room's photos on its walls, floor and furniture, and its LiDAR points in place.
enum PhotoScene {
    /// The photo side of a wall, just in front of the plain one. Windows stay part of the picture.
    static func wall(_ strip: WallStrip, _ model: PhotoModel, maxHeight: Double) -> SCNNode? {
        guard let texture = model.texture(strip.surfaceID.uuidString), let material = material(texture.jpeg) else { return nil }
        var face = strip
        face.extendStart = 0
        face.extendEnd = 0
        face.bottom = 0
        face.holes.removeAll { $0.kind == .window }
        let node = SCNNode()
        for panel in face.panels(maxHeight: maxHeight) {
            let corners = [(panel.from, panel.top), (panel.to, panel.top), (panel.to, panel.bottom), (panel.from, panel.bottom)].map { t, y in
                let p = strip.start + strip.direction * t - strip.outward * 0.006
                return (SCNVector3(p.x, y, p.y), CGPoint(x: t / texture.patch.width, y: 1 - y / texture.patch.height))
            }
            node.addChildNode(SCNNode(geometry: quad(corners, material)))
        }
        return node
    }

    /// `placed` is the outline on the plan and `scanned` the same outline as it was scanned.
    static func floor(_ placed: [Point], scanned: [Point], _ model: PhotoModel) -> SCNGeometry? {
        guard let texture = model.texture("floor"), let material = material(texture.jpeg), placed.count == scanned.count else { return nil }
        let triangles = Polygon.triangulate(placed)
        guard !triangles.isEmpty else { return nil }
        let patch = texture.patch
        let coordinates = scanned.map { p -> CGPoint in
            let q = SIMD3(p.x, 0, p.y) - patch.origin
            return CGPoint(x: (q * patch.right).sum() / patch.width, y: (q * patch.down).sum() / patch.height)
        }
        let geometry = SCNGeometry(sources: [SCNGeometrySource(vertices: placed.map { SCNVector3($0.x, 0.002, $0.y) }),
                                             SCNGeometrySource(textureCoordinates: coordinates)],
                                   elements: [SCNGeometryElement(indices: triangles.reversed().map(UInt32.init), primitiveType: .triangles)])
        geometry.firstMaterial = material
        return geometry
    }

    /// Furniture and points, which stay in scan coordinates and are moved as a whole.
    static func contents(of model: PhotoModel, placement: Placement, maxHeight: Double) -> SCNNode {
        let node = SCNNode()
        node.position = SCNVector3(placement.offset.x, 0, placement.offset.y)
        node.eulerAngles.y = SCNFloat(-placement.angle)
        for (patch, jpeg) in model.textures where patch.item != nil {
            guard let material = material(jpeg) else { continue }
            let corners = [(0.0, 0.0), (1, 0), (1, 1), (0, 1)].map { u, v in
                let p = patch.point(u * patch.width, v * patch.height)
                return (SCNVector3(p.x, p.y, p.z), CGPoint(x: u, y: v))
            }
            node.addChildNode(SCNNode(geometry: quad(corners, material)))
        }
        // Sorted from low to high, so a lower cut is just a shorter list.
        let count = model.dots.firstIndex { Double($0.position.y) > maxHeight } ?? model.dots.count
        if count > 0 { node.addChildNode(SCNNode(geometry: points(Array(model.dots.prefix(count))))) }
        node.enumerateHierarchy { child, _ in child.castsShadow = false }
        return node
    }

    private static func points(_ dots: [PhotoModel.Dot]) -> SCNGeometry {
        // SceneKit takes vertex colours as linear light, while pictures are sRGB.
        let linear = (0..<256).map { i -> Float in
            let c = Float(i) / 255
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        var positions: [Float] = [], colors: [Float] = []
        positions.reserveCapacity(dots.count * 3)
        colors.reserveCapacity(dots.count * 3)
        for d in dots {
            positions += [d.position.x, d.position.y, d.position.z]
            colors += [linear[Int(d.color.x)], linear[Int(d.color.y)], linear[Int(d.color.z)]]
        }
        func source(_ values: [Float], _ semantic: SCNGeometrySource.Semantic) -> SCNGeometrySource {
            SCNGeometrySource(data: values.withUnsafeBytes { Data($0) }, semantic: semantic, vectorCount: dots.count, usesFloatComponents: true,
                              componentsPerVector: 3, bytesPerComponent: 4, dataOffset: 0, dataStride: 12)
        }
        let element = SCNGeometryElement(indices: Array(0..<UInt32(dots.count)), primitiveType: .point)
        element.pointSize = 0.03
        element.minimumPointScreenSpaceRadius = 1
        element.maximumPointScreenSpaceRadius = 40
        let geometry = SCNGeometry(sources: [source(positions, .vertex), source(colors, .color)], elements: [element])
        let material = SCNMaterial()
        material.lightingModel = .constant
        geometry.firstMaterial = material
        return geometry
    }

    /// Four corners, clockwise from the top left as the viewer sees them.
    private static func quad(_ corners: [(SCNVector3, CGPoint)], _ material: SCNMaterial) -> SCNGeometry {
        let geometry = SCNGeometry(sources: [SCNGeometrySource(vertices: corners.map(\.0)), SCNGeometrySource(textureCoordinates: corners.map(\.1))],
                                   elements: [SCNGeometryElement(indices: [UInt32](arrayLiteral: 0, 2, 1, 0, 3, 2), primitiveType: .triangles)])
        geometry.firstMaterial = material
        return geometry
    }

    private static func material(_ jpeg: Data) -> SCNMaterial? {
        guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let m = SCNMaterial()
        // The light is already in the photo.
        m.lightingModel = .constant
        m.diffuse.contents = image
        m.diffuse.mipFilter = .linear
        m.diffuse.maxAnisotropy = 8
        // The winding depends on the direction the wall was scanned in; the plain wall behind hides the back.
        m.isDoubleSided = true
        return m
    }
}
