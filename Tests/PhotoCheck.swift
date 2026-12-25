import AppKit
import SceneKit
import simd

/// "Scans" a made-up room by rendering pictures of it, and checks that they end up in the right place.
@MainActor enum PhotoCheck {
    static func run(_ out: URL) throws {
        var house = House(name: "Photo", rooms: [House.sample().rooms[0]])
        let room = house.rooms[0]
        let floorY = -1.2

        // The real room: the model, a red poster, a chequered carpet and a green thing the scanner didn't report.
        let real = HouseScene.make(for: house, options: SceneOptions(cutWalls: false))
        HouseScene.addCameraAndLights(to: real)
        func add(_ x: Double, _ y: Double, _ z: Double, _ w: Double, _ h: Double, _ d: Double, _ color: NSColor) {
            let box = SCNBox(width: w, height: h, length: d, chamferRadius: 0)
            box.firstMaterial!.diffuse.contents = color
            box.firstMaterial!.lightingModel = .constant
            let node = SCNNode(geometry: box)
            node.position = SCNVector3(x, y, z)
            real.rootNode.addChildNode(node)
        }
        add(4.5, 1.5, 0.005, 0.6, 0.6, 0.01, .red)
        add(4.6, 0.5, 2.0, 0.3, 1.0, 0.3, .green)
        for i in 0..<4 { for j in 0..<4 where (i + j) % 2 == 0 { add(2.7 + Double(i) * 0.3, 0.003, 1.6 + Double(j) * 0.3, 0.3, 0.004, 0.3, .blue) } }

        let camera = SCNNode()
        camera.camera = SCNCamera()
        camera.camera!.zNear = 0.05
        camera.camera!.projectionDirection = .vertical
        camera.camera!.fieldOfView = 2 * atan(480 / 900.0) * 180 / .pi
        real.rootNode.addChildNode(camera)
        let renderer = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)
        renderer.scene = real
        renderer.pointOfView = camera
        var frames: [KeyFrame] = []
        for eye in [Point(x: 2.6, y: 1.2), Point(x: 3.4, y: 2.6), Point(x: 1.4, y: 3.2), Point(x: 2.8, y: 4.6)] {
            for step in 0..<16 {
                camera.eulerAngles = SCNVector3(step % 2 == 0 ? -0.65 : -0.1, Double(step) / 16 * 2 * .pi, 0)
                camera.position = SCNVector3(eye.x, 1.5, eye.y)
                let image = renderer.snapshot(atTime: 0, with: CGSize(width: 1280, height: 960), antialiasingMode: .multisampling4X)
                let w = 64, h = 48, pose = camera.simdWorldTransform
                var depth = [UInt16](repeating: 0, count: w * h)
                for y in 0..<h {
                    for x in 0..<w {
                        let ray = SIMD4<Float>((Float(x) + 0.5 - 32) * 20 / 900, -(Float(y) + 0.5 - 24) * 20 / 900, -1, 0)
                        let from = pose.columns.3, to = from + pose * ray * 8
                        let hit = real.rootNode.hitTestWithSegment(from: SCNVector3(from.x, from.y, from.z), to: SCNVector3(to.x, to.y, to.z), options: nil).first
                        if let p = hit?.worldCoordinates {
                            let q = pose.inverse * SIMD4(Float(p.x), Float(p.y), Float(p.z), 1)
                            depth[y * w + x] = UInt16(-q.z * 1000)
                        }
                    }
                }
                func wide(_ c: SIMD4<Float>) -> SIMD4<Double> { SIMD4(Double(c.x), Double(c.y), Double(c.z), Double(c.w)) }
                var pose64 = simd_double4x4(wide(pose.columns.0), wide(pose.columns.1), wide(pose.columns.2), wide(pose.columns.3))
                pose64.columns.3.y += floorY
                let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil)!
                frames.append(KeyFrame(jpeg: PhotoClassifier.jpeg(cg)!, width: 1280, height: 960, focal: SIMD2(900, 900), principal: SIMD2(640, 480),
                                       camera: pose64, depth: DepthMap(width: w, height: h, millimetres: depth)))
            }
        }
        for i in [0, 5] { try frames[i].jpeg.write(to: out.appending(path: "photo-frame\(i).jpg")) }

        // Through the files, as in the app
        let folder = FileManager.default.temporaryDirectory.appending(path: "HouseScanFrames-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FrameArchive(floorY: floorY, frames: frames).save(to: folder.appending(path: "frames"))
        let archive = try FrameArchive(folder: folder.appending(path: "frames"))
        check(archive.frames.count == frames.count && archive.frames[3].depth?.millimetres == frames[3].depth?.millimetres
              && archive.frames[3].camera == frames[3].camera, "scan pictures and depth survive storage")
        try archive.save(to: out.appending(path: "photo-frames"))
        var flat = archive
        for i in flat.frames.indices { flat.frames[i].depth = nil }

        for (name, source) in [("depth", archive), ("flat", flat)] {
            let started = Date()
            var model = PhotoBaker.bake(room, from: source)
            print("      \(name): \(String(format: "%.1f", -started.timeIntervalSinceNow)) s, \(model.textures.count) textures, \(model.dots.count) points")
            try model.save(to: folder.appending(path: name), key: "k")
            model = PhotoModel.load(from: folder.appending(path: name), key: "k")!
            check(PhotoModel.load(from: folder.appending(path: name), key: "other") == nil, "\(name): an outdated photo model is made again")

            let wall = room.walls[0]
            let texture = model.texture(wall.id.uuidString)!
            func color(_ t: (patch: PhotoPatch, jpeg: Data), _ p: SIMD3<Double>) -> NSColor {
                let rep = NSBitmapImageRep(data: t.jpeg)!, q = p - t.patch.origin
                return rep.colorAt(x: Int(simd_dot(q, t.patch.right) / t.patch.width * Double(rep.pixelsWide)),
                                   y: Int(simd_dot(q, t.patch.down) / t.patch.height * Double(rep.pixelsHigh)))!
            }
            func isRed(_ c: NSColor) -> Bool { c.redComponent > 0.7 && c.greenComponent < 0.35 }
            check(isRed(color(texture, SIMD3(4.27, 1.73, 0))) && isRed(color(texture, SIMD3(4.73, 1.27, 0)))
                  && !isRed(color(texture, SIMD3(4.12, 1.5, 0))) && !isRed(color(texture, SIMD3(4.5, 1.88, 0))), "\(name): the poster is where it hangs")
            let floor = model.texture("floor")!
            func isBlue(_ x: Double, _ z: Double) -> Bool { let c = color(floor, SIMD3(x, 0, z)); return c.blueComponent > 0.7 && c.redComponent < 0.35 }
            check(isBlue(2.7, 1.6) && !isBlue(3.0, 1.6) && isBlue(3.0, 1.9), "\(name): the carpet pattern is in place")
            if name == "depth" {
                let green = model.dots.filter { $0.color.y > 180 && $0.color.x < 90 && $0.color.z < 90 }
                let near = green.filter { abs($0.position.x - 4.6) < 0.2 && abs($0.position.z - 2) < 0.2 && $0.position.y < 1.05 }
                check(near.count > 60 && near.count > green.count * 9 / 10, "an object the scanner missed shows up in place (\(near.count) of \(green.count) points)")
                check(!model.dots.contains { $0.position.z < 0.04 || $0.position.y < 0.03 }, "walls and floor are not repeated as points")
            } else {
                check(model.textures.filter { $0.patch.item != nil }.count > 10, "furniture gets photos without depth")
            }

            // The room moved and turned, as in a house with more rooms
            house.rooms[0].placement = Placement(angle: 0.5, offset: Point(x: 3, y: -2))
            house.straighten()
            let scene = HouseScene.make(for: house, options: SceneOptions(), photos: [room.id: model])
            HouseScene.addCameraAndLights(to: scene)
            renderer.scene = scene
            renderer.pointOfView = scene.rootNode.childNode(withName: "Camera", recursively: false)
            let image = renderer.snapshot(atTime: 0, with: CGSize(width: 1000, height: 800), antialiasingMode: .multisampling4X)
            try NSBitmapImageRep(data: image.tiffRepresentation!)!.representation(using: .png, properties: [:])!.write(to: out.appending(path: "photo-\(name).png"))
        }
    }
}
