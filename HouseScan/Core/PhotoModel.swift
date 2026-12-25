import Foundation
import simd

/// A flat rectangle in room coordinates (x and z as in the scan, y above the floor) that gets a photo texture.
struct PhotoPatch: Codable, Equatable {
    /// "floor", the id of a wall, or the id of an item with the number of its side.
    var name: String
    /// The corner at texture coordinate (0, 0), which is the top left of the picture.
    var origin: SIMD3<Double>
    /// Unit vectors along the picture's width and down its height.
    var right: SIMD3<Double>
    var down: SIMD3<Double>
    var width: Double
    var height: Double
    /// Points to where the patch is seen from.
    var normal: SIMD3<Double>
    var item: UUID?

    func point(_ x: Double, _ y: Double) -> SIMD3<Double> { origin + right * x + down * y }
}

/// A room dressed with its own photos.
struct PhotoModel {
    struct Dot {
        var position: SIMD3<Float>
        var color: SIMD4<UInt8>
    }

    var textures: [(patch: PhotoPatch, jpeg: Data)] = []
    /// Coloured points of what stands in the room, lowest first.
    var dots: [Dot] = []

    func texture(_ name: String) -> (patch: PhotoPatch, jpeg: Data)? { textures.first { $0.patch.name == name } }

    // MARK: Files

    private struct Index: Codable {
        var key: String
        var patches: [PhotoPatch]
    }

    func save(to folder: URL, key: String) throws {
        let files = FileManager.default
        if files.fileExists(atPath: folder.path) { try files.removeItem(at: folder) }
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        for (i, t) in textures.enumerated() { try t.jpeg.write(to: folder.appending(path: "\(i).jpg")) }
        try dots.withUnsafeBytes { Data($0) }.write(to: folder.appending(path: "dots.bin"))
        try JSONEncoder().encode(Index(key: key, patches: textures.map(\.patch))).write(to: folder.appending(path: "index.json"), options: .atomic)
    }

    /// Nil when there is no saved model, or when it was made for other furniture or by an older version.
    static func load(from folder: URL, key: String) -> PhotoModel? {
        guard let data = try? Data(contentsOf: folder.appending(path: "index.json")),
              let index = try? JSONDecoder().decode(Index.self, from: data), index.key == key,
              let raw = try? Data(contentsOf: folder.appending(path: "dots.bin")) else { return nil }
        var model = PhotoModel()
        for (i, patch) in index.patches.enumerated() {
            guard let jpeg = try? Data(contentsOf: folder.appending(path: "\(i).jpg")) else { return nil }
            model.textures.append((patch, jpeg))
        }
        model.dots = raw.withUnsafeBytes { Array($0.bindMemory(to: Dot.self)) }
        return model
    }

    /// Changes when the model has to be made again.
    static func key(for room: Room) -> String {
        let items = room.furniture.map { f in
            [f.center.x, f.center.y, f.angle, f.width, f.depth, f.bottom, f.height].map { String(Int(($0 * 100).rounded())) }.joined(separator: ",")
        }
        return "\(PhotoBaker.version);" + items.joined(separator: ";")
    }
}
