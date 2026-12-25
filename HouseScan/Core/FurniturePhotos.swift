import CoreGraphics
import Foundation
import ImageIO
import simd
import Vision

/// A camera picture from the scan, with where the camera was.
struct KeyFrame {
    var jpeg: Data
    var width: Double
    var height: Double
    /// Focal lengths and image centre, in pixels of `jpeg`.
    var focal: SIMD2<Double>
    var principal: SIMD2<Double>
    /// ARKit's camera pose: x right, y up and z towards the viewer, for the picture as the sensor sees it.
    var camera: simd_double4x4
    /// 1 when the phone was held still, towards 0 when it moved and the picture may be blurred.
    var steadiness = 1.0
    var depth: DepthMap?
}

/// Finds the pictures that show an item best.
enum PhotoGeometry {
    struct View: Equatable {
        /// Pixels, clipped to the picture.
        var crop: CGRect
        var score: Double
    }

    static func project(_ world: SIMD3<Double>, in frame: KeyFrame) -> CGPoint? {
        let p = frame.camera.inverse * SIMD4(world, 1)
        let distance = -p.z
        guard distance > 0.1 else { return nil }
        return CGPoint(x: frame.principal.x + frame.focal.x * p.x / distance,
                       y: frame.principal.y - frame.focal.y * p.y / distance)
    }

    /// Nil when the item is out of view, too small in the picture or behind a wall.
    static func view(of item: Furniture, floorY: Double, walls: [Surface], in frame: KeyFrame) -> View? {
        let points = item.corners.flatMap { c in
            [item.bottom, item.top].map { project(SIMD3(c.x, floorY + $0, c.y), in: frame) }
        }
        guard !points.contains(nil) else { return nil }
        let xs = points.map { $0!.x }, ys = points.map { $0!.y }
        let box = CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
        let image = CGRect(x: 0, y: 0, width: frame.width, height: frame.height)
        let seen = box.intersection(image)
        guard !seen.isNull, box.width > 0, box.height > 0 else { return nil }
        let visible = seen.width * seen.height / (box.width * box.height)
        // Large items like a sofa or bed rarely fit in one picture.
        guard visible > (item.longSide > 1.4 ? 0.35 : 0.55), max(seen.width, seen.height) > 0.12 * frame.width else { return nil }

        let eye = Point(x: frame.camera.columns.3.x, y: frame.camera.columns.3.z)
        // Stop short of the item, which may stand against the wall it is seen on.
        let sight = item.center - eye
        let reach = sight.length - max(0.3, min(item.width, item.depth) / 2)
        if reach > 0, walls.contains(where: { crosses(eye, eye + sight.normalized * reach, $0.start, $0.end) }) { return nil }

        let filled = seen.width * seen.height / (frame.width * frame.height)
        let margin = 0.1 * max(seen.width, seen.height)
        return View(crop: seen.insetBy(dx: -margin, dy: -margin).intersection(image).integral,
                    score: visible * min(1, filled / 0.2) * frame.steadiness)
    }

    static func crosses(_ a: Point, _ b: Point, _ c: Point, _ d: Point) -> Bool {
        let u = b - a, v = d - c, w = c - a, k = u.cross(v)
        guard abs(k) > 1e-9 else { return false }
        let s = w.cross(v) / k, t = w.cross(u) / k
        return s > 0 && s < 1 && t > 0 && t < 1
    }

    /// How to turn the sensor's picture so that up in the room is up in the photo.
    static func orientation(of camera: simd_double4x4) -> CGImagePropertyOrientation {
        let right = camera.columns.0.y, up = camera.columns.1.y
        if abs(up) >= abs(right) { return up >= 0 ? .up : .down }
        return right < 0 ? .right : .left
    }
}

struct FurniturePhotoResult {
    var guesses: [UUID: PhotoGuess] = [:]
    var photos: [UUID: Data] = [:]
    /// Everything the image recognition saw, kept with the scan to improve the rules later.
    var labels: [String: [String: Double]] = [:]
}

/// Recognises furniture in pictures with Apple's on-device image classifier.
enum PhotoClassifier {
    /// Classifier label to furniture, per scanner category. Other labels are ignored: a photo of a chair
    /// often shows the table next to it as well.
    static let meanings: [Furniture.Kind: [String: Furniture.Kind]] = [
        .chair: ["armchair": .armchair, "swivel_chair": .officeChair, "stool": .stool, "bench": .bench, "high_chair": .highChair,
                 "folding_chair": .chair],
        .sofa: ["armchair": .armchair, "bench": .bench, "bed": .bed],
        .table: ["fireplace": .fireplace, "desk": .desk, "computer_keyboard": .desk, "computer_monitor": .desk, "piano": .piano, "bench": .bench,
                 "laundry_machine": .washerDryer, "refrigerator": .refrigerator, "dishwasher": .dishwasher,
                 "kitchen_countertop": .kitchenCounter],
        .storage: ["bookshelf": .bookshelf, "closet": .wardrobe, "kitchen_countertop": .kitchenCounter, "piano": .piano,
                   "laundry_machine": .washerDryer, "refrigerator": .refrigerator, "dishwasher": .dishwasher,
                   "fireplace": .fireplace, "aquarium": .aquarium],
        .bed: ["crib": .crib, "sofa": .sofa],
        .oven: ["microwave": .microwave],
        .television: ["computer_monitor": .monitor],
        .washerDryer: ["dishwasher": .dishwasher],
        .dishwasher: ["laundry_machine": .washerDryer],
    ]

    /// Averages the photos and picks the best label that makes sense for this category.
    static func guess(_ category: Furniture.Kind, from photos: [[String: Double]]) -> PhotoGuess? {
        guard let table = meanings[category], !photos.isEmpty else { return nil }
        var best: [Furniture.Kind: Double] = [:]
        for (label, kind) in table {
            let mean = photos.reduce(0) { $0 + ($1[label] ?? 0) } / Double(photos.count)
            best[kind] = max(best[kind] ?? 0, mean)
        }
        return best.max { $0.value < $1.value }.map { PhotoGuess(kind: $0.key, confidence: $0.value) }
    }

    static func guesses(for items: [Furniture], from saved: [String: [String: Double]]) -> [UUID: PhotoGuess] {
        items.reduce(into: [:]) { result, item in
            if let labels = saved[item.id.uuidString] { result[item.id] = guess(item.kind, from: [labels]) }
        }
    }

    static func labels(in image: CGImage) -> [String: Double] {
        let request = VNClassifyImageRequest()
        try? VNImageRequestHandler(cgImage: image).perform([request])
        return Dictionary((request.results ?? []).filter { $0.confidence > 0.05 }.map { ($0.identifier, Double($0.confidence)) },
                          uniquingKeysWith: max)
    }

    /// Slow: call it off the main thread.
    static func look(at items: [Furniture], floorY: Double, walls: [Surface], in frames: [KeyFrame]) -> FurniturePhotoResult {
        var result = FurniturePhotoResult()
        for item in items {
            if Task.isCancelled { break }
            autoreleasepool {
                let views = frames.compactMap { frame in
                    PhotoGeometry.view(of: item, floorY: floorY, walls: walls, in: frame).map { (frame, $0) }
                }
                let photos = views.sorted { $0.1.score > $1.1.score }.prefix(3).compactMap { cut($0.1.crop, from: $0.0) }
                guard !photos.isEmpty else { return }
                let labels = photos.map(Self.labels)
                result.photos[item.id] = jpeg(photos[0])
                result.guesses[item.id] = guess(item.kind, from: labels)
                result.labels[item.id.uuidString] = labels.reduce(into: [:]) { sum, one in
                    for (label, value) in one { sum[label, default: 0] += value / Double(labels.count) }
                }
            }
        }
        return result
    }

    /// Cuts out part of a picture and turns it upright.
    static func cut(_ crop: CGRect, from frame: KeyFrame) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(frame.jpeg as CFData, nil),
              let part = CGImageSourceCreateImageAtIndex(source, 0, nil)?.cropping(to: crop) else { return nil }
        let turn: Double
        switch PhotoGeometry.orientation(of: frame.camera) {
        case .right: turn = -.pi / 2
        case .left: turn = .pi / 2
        case .down: turn = .pi
        default: return part
        }
        let w = Double(part.width), h = Double(part.height)
        let size = turn == .pi ? CGSize(width: w, height: h) : CGSize(width: h, height: w)
        guard let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.translateBy(x: size.width / 2, y: size.height / 2)
        context.rotate(by: turn)
        context.draw(part, in: CGRect(x: -w / 2, y: -h / 2, width: w, height: h))
        return context.makeImage()
    }

    static func jpeg(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let target = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(target, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        return CGImageDestinationFinalize(target) ? data as Data : nil
    }
}
