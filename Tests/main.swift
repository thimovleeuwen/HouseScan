// Run with Tests/check.sh. Also writes sample exports to the folder given as argument.
import SceneKit
import simd
import SwiftUI
import Vision

var failures = 0
func check(_ ok: Bool, _ what: String) {
    print(ok ? "ok    \(what)" : "FAIL  \(what)")
    if !ok { failures += 1 }
}
func near(_ a: Double, _ b: Double, _ tolerance: Double = 1e-6) -> Bool { abs(a - b) < tolerance }
func near(_ a: Point, _ b: Point) -> Bool { a.distance(to: b) < 1e-6 }

let house = House.sample()
let living = house.rooms[0]

// Geometry
check(near(living.area, 5.2 * 3.4 + 3.6 * 2), "area of an L-shaped room")
for outline in [living.floor, living.floor.reversed()] {
    let t = Polygon.triangulate(outline)
    let sum = stride(from: 0, to: t.count, by: 3).reduce(0) { $0 + Polygon.area([outline[t[$1]], outline[t[$1 + 1]], outline[t[$1 + 2]]]) }
    check(near(sum, living.area), "triangles cover the floor exactly")
}
let shuffled = [living.walls[3], living.walls[0], living.walls[5], living.walls[1], living.walls[4], living.walls[2]]
    .enumerated().map { $0.offset % 2 == 0 ? ($0.element.start, $0.element.end) : ($0.element.end, $0.element.start) }
check(near(Polygon.area(Polygon.outline(from: shuffled)), living.area), "outline from loose, shuffled walls")

// RoomPlan transforms: a wall turned 90° around y, centred at (1, 1.3, 2)
var turned = simd_float4x4(simd_quatf(angle: .pi / 2, axis: [0, 1, 0]))
turned.columns.3 = [1, 1.3, 2, 1]
let (a, b) = PlanProjection.segment(width: 4, transform: turned)
check(a.distance(to: Point(x: 1, y: 4)) < 1e-5 && b.distance(to: Point(x: 1, y: 0)) < 1e-5, "wall transform to plan")
check(near(PlanProjection.angle(of: turned), -.pi / 2, 1e-5), "object angle to plan")

// Placement
let p1 = Placement(angle: 0.3, offset: Point(x: 1, y: 2)), p2 = Placement(angle: -1, offset: Point(x: -4, y: 1))
check(near(p1.then(p2).apply(Point(x: 3, y: 5)), p2.apply(p1.apply(Point(x: 3, y: 5)))), "placements combine in order")

// A house scanned at an odd angle comes out straight, and moves follow the finger
var crooked = house
let twist = Placement(angle: 0.4, offset: Point(x: 7, y: -3))
crooked.rooms = house.rooms.map { $0.moved(by: twist) }
crooked.straighten()
check(near(crooked.planAngle, -0.4), "house is straightened")
let id = crooked.rooms[1].id
let before = crooked.placedRooms()[1].center
crooked.moveRoom(id, byPlanOffset: Point(x: 0.5, y: 0.25))
check(near(crooked.placedRooms()[1].center, before + Point(x: 0.5, y: 0.25)), "drag moves a room along the plan")
crooked.rotateRoom(id, by: 0.7)
check(near(crooked.placedRooms()[1].center, before + Point(x: 0.5, y: 0.25)), "room turns around its own centre")

// A scan without shared coordinates is parked straight and clear of the house
var stray = house.rooms[1].moved(by: Placement(angle: 1.1, offset: Point(x: 50, y: 50)))
stray.id = UUID()
stray.placement = crooked.parkingPlacement(for: stray)
let taken = Bounds(crooked.placedRooms(on: 0).flatMap(\.floor))!
crooked.rooms.append(stray)
let parked = crooked.placedRooms().last!
check(near(Bounds(parked.floor)!.min.x, taken.max.x + 1), "unaligned room is parked beside the house")
check(near(House.dominantAngle(of: parked.walls), 0), "unaligned room is parked straight")

// Walls
let ground = house.placedRooms(on: 0)
let strips = WallBuilder.strips(for: ground)
let hallWest = strips.first { $0.roomID == ground[2].id && near($0.start.x, 5.35) && near($0.end.x, 5.35) }!
check(near(hallWest.thickness, 0.075), "neighbours share the wall gap")
check(hallWest.outward.x < -0.9, "walls grow away from the room")
check(hallWest.holes.contains { $0.kind == .door }, "a door seen from one side cuts both faces")
let inner = strips.first { $0.roomID == living.id && near($0.start.y, 3.4) && near($0.end.y, 3.4) }!
check(inner.extendStart > 0 && inner.extendEnd == 0, "only outside corners are extended")
let kitchenTop = strips.first { $0.roomID == ground[1].id && near($0.start.y, 3.55) && near($0.end.y, 3.55) }!
check(kitchenTop.holes.count == 1, "one hole for one door")
let front = strips.first { $0.roomID == living.id && near($0.start.y, 0) && near($0.end.y, 0) }!
let solid = front.panels().reduce(0) { $0 + ($1.to - $1.from) * ($1.top - $1.bottom) }
check(near(solid, (5.2 + front.extendStart + front.extendEnd) * 2.6 - 2.6 * 1.3), "window is cut out of the wall")
check(front.panels(maxHeight: 1.2).allSatisfy { $0.top <= 1.2 }, "walls can be cut low")

// Furniture recognition
func thing(_ kind: Furniture.Kind, _ x: Double, _ y: Double, _ w: Double, _ d: Double, _ h: Double, bottom: Double = 0) -> Detection {
    Detection(item: Furniture(kind: kind, center: Point(x: x, y: y), angle: 0, width: w, depth: d, bottom: bottom, height: h))
}
func kinds(_ all: Detection..., photos: [UUID: PhotoGuess] = [:]) -> [Furniture.Kind] {
    let found = FurnitureRecognizer.recognize(all, photos: photos)
    return all.compactMap { d in found.first { $0.id == d.item.id }?.kind }
}
var swivel = thing(.chair, 0, 0.6, 0.6, 0.6, 1)
swivel.seat = .swivel
check(kinds(thing(.table, 0, 0, 1.4, 0.7, 0.75), swivel) == [.desk, .officeChair], "table with an office chair is a desk")
check(kinds(thing(.table, 0, 0, 1.8, 0.9, 0.75), thing(.chair, -0.4, 0.6, 0.5, 0.5, 0.9), thing(.chair, 0.4, 0.6, 0.5, 0.5, 0.9))
      == [.diningTable, .chair, .chair], "table with chairs is a dining table")
check(kinds(thing(.table, 0, 0, 1, 0.6, 0.4), thing(.table, 3, 0, 0.5, 0.5, 0.5)) == [.coffeeTable, .sideTable], "low tables")
check(kinds(thing(.storage, 0, 0, 1.6, 0.4, 0.5), thing(.television, 0, 0, 1.2, 0.1, 0.7, bottom: 0.6)) == [.tvUnit, .television], "cabinet under a TV")
check(kinds(thing(.storage, 0, 0, 3, 0.6, 0.92), thing(.stove, 0, 0, 0.6, 0.5, 0.05, bottom: 0.9), thing(.storage, 0, 0, 3, 0.4, 0.7, bottom: 1.5))
      == [.kitchenCounter, .stove, .wallCabinet], "kitchen counter, hob and wall cabinet")
let twice = FurnitureRecognizer.recognize([thing(.chair, 0, 0, 0.5, 0.5, 0.03), thing(.chair, 0, 0.05, 0.5, 0.6, 1.1)])
check(twice.count == 1 && twice[0].height == 1.1, "an item seen twice is kept once, the better one")
let flat = FurnitureRecognizer.recognize([thing(.table, 0, 0, 1.1, 0.6, 0.04)])
check(flat.count == 1 && flat[0].height > 0.6 && flat[0].isUnsure == true, "a flat table gets a normal height and a question mark")
let patch = FurnitureRecognizer.recognize([thing(.table, 0, 0, 1.1, 0.6, 0.04), thing(.table, 0.2, 0, 0.5, 0.5, 0.5)])
check(patch.count == 1 && patch[0].kind == .sideTable, "a flat patch around a real item is dropped")
let inside = FurnitureRecognizer.recognize([thing(.chair, 0, 0, 0.7, 0.6, 0.9), thing(.table, 0, 0, 0.8, 0.6, 0.5)])
check(inside.contains { $0.kind == .armchair && $0.isUnsure == true }, "a chair inside a low table gets a question mark")
let shelf = thing(.storage, 0, 0, 0.8, 0.3, 1.9)
check(kinds(shelf, photos: [shelf.item.id: PhotoGuess(kind: .bookshelf, confidence: 0.6)]) == [.bookshelf], "a photo names a cabinet")
check(kinds(shelf, photos: [shelf.item.id: PhotoGuess(kind: .piano, confidence: 0.2)]) == [.storage], "a weak photo guess is ignored")
let bedside = kinds(thing(.bed, 0, 0, 1.6, 2, 0.6), thing(.table, 1.05, -0.7, 0.45, 0.45, 0.68), thing(.table, 3, 0, 0.45, 0.45, 0.68))
check(bedside == [.bed, .nightstand, .table], "a small table beside the bed is a nightstand")
let rack = kinds(thing(.storage, 0, 0, 1.3, 0.45, 0.77), thing(.television, 0, 0, 1, 0.1, 0.6, bottom: 0.78), thing(.table, 1.1, 0, 0.8, 0.5, 0.6))
check(rack == [.tvUnit, .television, .sideTable], "a low table against the TV unit is no coffee table")
let stack = FurnitureRecognizer.recognize([thing(.washerDryer, 0, 0, 0.6, 0.7, 1.3, bottom: 0.5)])[0]
check(stack.bottom == 0 && near(stack.height, 1.8), "a stacked washer and dryer stand on the floor")
let mantel = thing(.table, 0, 0, 1.2, 0.4, 1)
let fire = [mantel.item.id: PhotoGuess(kind: .fireplace, confidence: 0.26)]
check(kinds(mantel, photos: fire) == [.fireplace], "a photo names a fireplace")
var edited = mantel.item, moved = mantel.item, extra = mantel.item
edited.kind = .bench
edited.isEdited = true
moved.center = Point(x: 2, y: 2)
extra.id = UUID()
check(FurnitureRecognizer.refine([edited, extra], with: [mantel], photos: fire) == [edited, extra], "corrections by hand survive an upgrade")
let refined = FurnitureRecognizer.refine([moved], with: [mantel], photos: fire)[0]
check(refined.kind == .fireplace && refined.center == moved.center, "an upgrade renames an item where it was put")
check(FurnitureRecognizer.refine([], with: [mantel], photos: fire).isEmpty, "a deleted item stays deleted")
let known = Set(try VNClassifyImageRequest().supportedIdentifiers())
check(PhotoClassifier.meanings.values.allSatisfy { $0.keys.allSatisfy(known.contains) }, "image recognition knows every label used")
check(Furniture.Kind.allCases.allSatisfy { NSImage(systemSymbolName: $0.icon, accessibilityDescription: nil) != nil }, "every kind has an icon")

// Photos: a camera at eye height, 3 m in front of an item, looking along -z with the phone upright
func frame(_ camera: simd_double4x4, _ jpeg: Data = Data()) -> KeyFrame {
    KeyFrame(jpeg: jpeg, width: 1280, height: 960, focal: SIMD2(900, 900), principal: SIMD2(640, 480), camera: camera)
}
var upright = simd_double4x4(1)
upright.columns.3 = SIMD4(0, 0, 3, 1)
let portrait = simd_double4x4(SIMD4(0, -1, 0, 0), SIMD4(1, 0, 0, 0), SIMD4(0, 0, 1, 0), SIMD4(0, 0, 3, 1))
let target = Furniture(kind: .storage, center: .zero, angle: 0, width: 1, depth: 0.4, bottom: 0, height: 1)
let head = PhotoGeometry.project(SIMD3(0.5, 0.5, 0), in: frame(upright))!
check(near(head.x, 790) && near(head.y, 330), "camera projection")
let seen = PhotoGeometry.view(of: target, floorY: -0.5, walls: [], in: frame(upright))
check(seen.map { abs($0.crop.midX - 640) < 2 && abs($0.crop.midY - 480) < 2 && $0.crop.width > 300 } ?? false, "item is found in the picture")
let blocking = Surface(kind: .wall, start: Point(x: -2, y: 1.5), end: Point(x: 2, y: 1.5), bottom: 0, height: 2.5)
let behind = Surface(kind: .wall, start: Point(x: -2, y: -0.2), end: Point(x: 2, y: -0.2), bottom: 0, height: 2.5)
check(PhotoGeometry.view(of: target, floorY: -0.5, walls: [blocking], in: frame(upright)) == nil, "a wall in between hides the item")
check(PhotoGeometry.view(of: target, floorY: -0.5, walls: [behind], in: frame(upright)) != nil, "a wall behind the item doesn't")
var away = upright
away.columns.3.z = -3
check(PhotoGeometry.view(of: target, floorY: -0.5, walls: [], in: frame(away)) == nil, "an item behind the camera isn't photographed")
do {
    // Upper half of the room white, lower half black, as a portrait phone sees it: up in the room is left in the picture.
    let c = CGContext(data: nil, width: 1280, height: 960, bitsPerComponent: 8, bytesPerRow: 0,
                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    let top = PhotoGeometry.project(SIMD3(0, 1, 0), in: frame(portrait))!
    c.setFillColor(CGColor(gray: 1, alpha: 1))
    c.fill(top.x < 640 ? CGRect(x: 0, y: 0, width: 640, height: 960) : CGRect(x: 640, y: 0, width: 640, height: 960))
    let photo = PhotoClassifier.cut(CGRect(x: 340, y: 330, width: 600, height: 300), from: frame(portrait, PhotoClassifier.jpeg(c.makeImage()!)!))!
    let pixels = NSBitmapImageRep(cgImage: photo)
    check(photo.width == 300 && photo.height == 600 && pixels.colorAt(x: 150, y: 20)!.redComponent > 0.9
          && pixels.colorAt(x: 150, y: 580)!.redComponent < 0.1, "portrait photos are turned upright")
}

// Doors
var doors = house
let doorID = living.surfaces.first { $0.kind == .door }!.id
func leaf() -> DoorLeaf { DoorLeaf(doors.rooms[0].surfaces.first { $0.id == doorID }!, in: doors.rooms[0]) }
func opened() -> Point { leaf().arc.last! }
check(near(leaf().hinge, Point(x: 5.2, y: 2.3)) && near(opened(), Point(x: 4.3, y: 2.3)), "a door opens into its room by default")
doors.changeSwing(of: doorID) { $0.hingeAtEnd.toggle() }
check(near(leaf().hinge, Point(x: 5.2, y: 3.2)) && near(leaf().arc[0], Point(x: 5.2, y: 2.3)) && near(opened(), Point(x: 4.3, y: 3.2)), "hinge on the other side")
doors.changeSwing(of: doorID) { $0.opensOut.toggle() }
check(near(opened(), Point(x: 6.1, y: 3.2)), "door opens the other way")
var seenTwice = doors.rooms[0]
seenTwice.id = UUID()
for i in seenTwice.surfaces.indices { seenTwice.surfaces[i].id = UUID(); seenTwice.surfaces[i].swing = nil }
for pair in [[seenTwice, doors.rooms[0]], [doors.rooms[0], seenTwice]] {
    let found = WallBuilder.uniqueOpenings(in: pair).filter { $0.kind == .door }
    check(found.count == 1 && found[0].id == doorID, "the door set by hand wins from its copy")
}
let doorPlan = FloorPlanDrawing(rooms: [doors.rooms[0]])
check(doorPlan.door(near: Point(x: 5.1, y: 2.8), within: 0.2) == doorID && doorPlan.door(near: Point(x: 2, y: 2), within: 0.2) == nil
      && doorPlan.door(sweeping: Point(x: 5.6, y: 2.9)) == doorID, "a tap finds the door")
check((try? JSONDecoder().decode(House.self, from: JSONEncoder().encode(doors)))?.rooms[0].surfaces == doors.rooms[0].surfaces, "door swings are saved")

// Editing
let chairID = crooked.rooms[0].furniture[4].id
let chairSpot = crooked.placedRooms()[0].furniture[4].center
crooked.moveFurniture(chairID, byPlanOffset: Point(x: 0.3, y: -0.2))
check(near(crooked.placedRooms()[0].furniture[4].center, chairSpot + Point(x: 0.3, y: -0.2)), "drag moves an item along the plan")
crooked.removeFurniture(chairID)
check(crooked.furniture(chairID) == nil, "an item can be deleted")

try MainActor.assumeIsolated {
    // Storage
    let folder = FileManager.default.temporaryDirectory.appending(path: "HouseScanCheck-\(UUID().uuidString)")
    let store = HouseStore(root: folder)
    store.save(house)
    let again = HouseStore(root: folder)
    check(again.houses.count == 1 && again.houses[0].rooms.map(\.floor) == house.rooms.map(\.floor), "house survives a restart")
    try Data("broken".utf8).write(to: folder.appending(path: "\(house.id.uuidString)/house.json"))
    let damaged = HouseStore(root: folder)
    check(damaged.houses.isEmpty && damaged.errorMessage != nil, "a damaged file is reported")
    try FileManager.default.removeItem(at: folder)

    // Exports
    let out = URL(filePath: CommandLine.arguments[1])
    for kind in ExportKind.allCases {
        for url in try Exporter.export(house, as: kind) {
            let size = try Data(contentsOf: url).count
            check(size > 5_000, "export \(url.lastPathComponent) (\(size / 1000) kB)")
            let copy = out.appending(path: url.lastPathComponent)
            try? FileManager.default.removeItem(at: copy)
            try FileManager.default.copyItem(at: url, to: copy)
        }
    }
    // 3D pictures
    let renderer = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)
    for (name, options) in [("3d-ground", SceneOptions(level: 0)), ("3d-all", SceneOptions(cutWalls: false))] {
        let scene = HouseScene.make(for: house, options: options)
        HouseScene.addCameraAndLights(to: scene)
        renderer.scene = scene
        renderer.pointOfView = scene.rootNode.childNode(withName: "Camera", recursively: false)
        let image = renderer.snapshot(atTime: 0, with: CGSize(width: 1000, height: 800), antialiasingMode: .multisampling4X)
        let png = NSBitmapImageRep(data: image.tiffRepresentation!)!.representation(using: .png, properties: [:])!
        try png.write(to: out.appending(path: "\(name).png"))
    }
}
try MainActor.assumeIsolated { try PhotoCheck.run(URL(filePath: CommandLine.arguments[1])) }
print(failures == 0 ? "All checks passed" : "\(failures) checks failed")
exit(failures == 0 ? 0 : 1)
