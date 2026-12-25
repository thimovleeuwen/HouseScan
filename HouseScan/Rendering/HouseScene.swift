import SceneKit

struct SceneOptions: Equatable {
    var level: Int?
    var showFurniture = true
    /// Cuts the walls at waist height so you can look into the rooms.
    var cutWalls = true
}

/// Builds the 3D model, in metres with y up.
enum HouseScene {
    private static let slab = 0.25

    static func make(for house: House, options: SceneOptions, photos: [UUID: PhotoModel] = [:]) -> SCNScene {
        let scene = SCNScene()
        let model = SCNNode()
        model.name = "House"
        var elevation = 0.0
        for level in house.levels {
            let rooms = house.placedRooms(on: level)
            if options.level == nil || options.level == level {
                let node = levelNode(rooms, of: house, options: options, photos: photos)
                node.name = House.levelName(level)
                node.position.y = SCNFloat(elevation)
                model.addChildNode(node)
            }
            elevation += (rooms.map(\.ceilingHeight).max() ?? 2.5) + slab
        }
        scene.rootNode.addChildNode(model)
        return scene
    }

    /// Lights and camera are only for the screen and stay out of exported files.
    static func addCameraAndLights(to scene: SCNScene) {
        let (low, high) = scene.rootNode.boundingBox
        let center = SCNVector3((low.x + high.x) / 2, (low.y + high.y) / 2, (low.z + high.z) / 2)
        let dx = high.x - low.x, dy = high.y - low.y, dz = high.z - low.z
        let radius = max(2, (dx * dx + dy * dy + dz * dz).squareRoot() / 2)

        let camera = SCNNode()
        camera.name = "Camera"
        camera.camera = SCNCamera()
        camera.camera?.fieldOfView = 45
        camera.camera?.zNear = 0.05
        camera.camera?.zFar = 500
        let distance = radius * 2.7
        camera.position = SCNVector3(center.x + distance * 0.35, center.y + distance * 0.75, center.z + distance * 0.56)
        camera.look(at: center)
        scene.rootNode.addChildNode(camera)

        let sun = SCNNode()
        sun.light = SCNLight()
        sun.light?.type = .directional
        sun.light?.intensity = 750
        sun.light?.castsShadow = true
        sun.light?.shadowMode = .deferred
        sun.light?.shadowRadius = 6
        sun.light?.shadowBias = 4
        sun.light?.shadowMapSize = CGSize(width: 4096, height: 4096)
        sun.light?.shadowSampleCount = 16
        sun.light?.shadowColor = CGColor(gray: 0, alpha: 0.35)
        sun.light?.automaticallyAdjustsShadowProjection = true
        sun.position = SCNVector3(center.x + radius, center.y + radius * 2, center.z + radius * 0.4)
        sun.look(at: center)
        scene.rootNode.addChildNode(sun)

        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.intensity = 450
        scene.rootNode.addChildNode(ambient)
    }

    private static func levelNode(_ rooms: [Room], of house: House, options: SceneOptions, photos: [UUID: PhotoModel]) -> SCNNode {
        let node = SCNNode()
        for room in rooms {
            let photo = photos[room.id], scanned = house.rooms.first { $0.id == room.id }
            let pictured = photo.flatMap { p in scanned.flatMap { PhotoScene.floor(room.floor, scanned: $0.floor, p) } }
            if let geometry = pictured ?? floor(room.floor) {
                let floorNode = SCNNode(geometry: geometry)
                floorNode.name = "\(room.name) floor"
                node.addChildNode(floorNode)
            }
            if options.showFurniture {
                if let photo, let scanned {
                    let placement = scanned.placement.then(Placement(angle: house.planAngle))
                    node.addChildNode(PhotoScene.contents(of: photo, placement: placement, maxHeight: options.cutWalls ? 2 : .infinity))
                }
                // Items that no picture shows keep their plain shape.
                let pictured = Set(photo?.textures.compactMap(\.patch.item) ?? [])
                for item in room.furniture where photo?.dots.isEmpty != false && !pictured.contains(item.id) { node.addChildNode(FurnitureModel.node(for: item)) }
            }
        }
        for strip in WallBuilder.strips(for: rooms) {
            if let photo = photos[strip.roomID], let face = PhotoScene.wall(strip, photo, maxHeight: options.cutWalls ? 1.2 : .infinity) {
                node.addChildNode(face)
            }
            for panel in strip.panels(maxHeight: options.cutWalls ? 1.2 : .infinity) {
                node.addChildNode(slab(of: strip, panel, inset: 0, wall))
            }
            for hole in strip.holes where hole.bottom < 0.01 {
                // Floor in the doorway, between the two rooms.
                let sill = WallStrip.Panel(from: hole.from, to: hole.to, bottom: -0.02, top: 0)
                node.addChildNode(slab(of: strip, sill, inset: 0, wood))
            }
            for hole in strip.holes where hole.kind == .window {
                let top = options.cutWalls ? min(hole.top, 1.2) : hole.top
                if top - hole.bottom > 0.01 {
                    let pane = WallStrip.Panel(from: hole.from, to: hole.to, bottom: hole.bottom, top: top)
                    node.addChildNode(slab(of: strip, pane, inset: 0.4, glass))
                }
            }
        }
        return node
    }

    private static func slab(of strip: WallStrip, _ panel: WallStrip.Panel, inset: Double, _ material: SCNMaterial) -> SCNNode {
        let quad = strip.quad(from: panel.from, to: panel.to)
        let center = quad.reduce(.zero, +) * 0.25
        return box(width: panel.to - panel.from, height: panel.top - panel.bottom, depth: strip.thickness * (1 - 2 * inset),
                   at: center, bottom: panel.bottom, angle: atan2(strip.direction.y, strip.direction.x), material)
    }

    private static func box(width: Double, height: Double, depth: Double, at center: Point, bottom: Double,
                            angle: Double, _ material: SCNMaterial) -> SCNNode {
        let shape = SCNBox(width: width, height: height, length: depth, chamferRadius: 0)
        shape.firstMaterial = material
        let node = SCNNode(geometry: shape)
        node.position = SCNVector3(center.x, bottom + height / 2, center.y)
        node.eulerAngles.y = SCNFloat(-angle)
        return node
    }

    private static func floor(_ outline: [Point]) -> SCNGeometry? {
        let triangles = Polygon.triangulate(outline)
        guard !triangles.isEmpty else { return nil }
        let vertices = outline.map { SCNVector3($0.x, 0, $0.y) }
        let normals = outline.map { _ in SCNVector3(0, 1, 0) }
        // The plan's y axis is z in 3D, which flips the winding.
        let indices = triangles.reversed().map(UInt32.init)
        let geometry = SCNGeometry(sources: [SCNGeometrySource(vertices: vertices), SCNGeometrySource(normals: normals)],
                                   elements: [SCNGeometryElement(indices: Array(indices), primitiveType: .triangles)])
        geometry.firstMaterial = wood
        return geometry
    }

    // MARK: Materials

    private static let wall = material(0.95, 0.94, 0.91)
    private static let wood = material(0.78, 0.66, 0.51, doubleSided: true)
    private static let glass = material(0.6, 0.8, 0.9, alpha: 0.4)

    static func material(_ r: Double, _ g: Double, _ b: Double, alpha: Double = 1, doubleSided: Bool = false) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = CGColor(srgbRed: r, green: g, blue: b, alpha: 1)
        m.roughness.contents = 0.85
        m.metalness.contents = 0.0
        m.transparency = alpha
        m.isDoubleSided = doubleSided
        return m
    }
}

#if os(macOS)
typealias SCNFloat = CGFloat
#else
typealias SCNFloat = Float
#endif
