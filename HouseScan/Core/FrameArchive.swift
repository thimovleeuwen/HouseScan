import Foundation
import simd

/// LiDAR distances for one picture, in millimetres along the viewing direction. 0 means unknown.
struct DepthMap {
    var width: Int
    var height: Int
    var millimetres: [UInt16]
}

/// The pictures of one room scan on disk, so that the photo model can be made, and made better, at any time.
struct FrameArchive {
    private struct Entry: Codable {
        var width, height: Double
        var focal, principal: SIMD2<Double>
        var camera: [Double]
        var steadiness: Double
        var depthWidth: Int?
        var depthHeight: Int?
    }
    private struct Index: Codable {
        var floorY: Double
        var frames: [Entry]
    }

    var floorY: Double
    var frames: [KeyFrame]

    func save(to folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var entries: [Entry] = []
        for (i, f) in frames.enumerated() {
            try f.jpeg.write(to: folder.appending(path: "\(i).jpg"))
            if let depth = f.depth {
                let raw = depth.millimetres.withUnsafeBytes { Data($0) }
                try (raw as NSData).compressed(using: .lzfse).write(to: folder.appending(path: "\(i).depth"))
            }
            let c = f.camera
            entries.append(Entry(width: f.width, height: f.height, focal: f.focal, principal: f.principal,
                                 camera: [c.columns.0, c.columns.1, c.columns.2, c.columns.3].flatMap { [$0.x, $0.y, $0.z, $0.w] },
                                 steadiness: f.steadiness, depthWidth: f.depth?.width, depthHeight: f.depth?.height))
        }
        // Last, so that a half-written archive is never read.
        try JSONEncoder().encode(Index(floorY: floorY, frames: entries)).write(to: folder.appending(path: "index.json"), options: .atomic)
    }

    static func exists(in folder: URL) -> Bool { FileManager.default.fileExists(atPath: folder.appending(path: "index.json").path) }

    init(floorY: Double, frames: [KeyFrame]) {
        self.floorY = floorY
        self.frames = frames
    }

    init(folder: URL) throws {
        let index = try JSONDecoder().decode(Index.self, from: Data(contentsOf: folder.appending(path: "index.json")))
        floorY = index.floorY
        frames = try index.frames.enumerated().compactMap { i, e in
            guard e.camera.count == 16 else { return nil }
            let c = (0..<4).map { SIMD4(e.camera[$0 * 4], e.camera[$0 * 4 + 1], e.camera[$0 * 4 + 2], e.camera[$0 * 4 + 3]) }
            var frame = KeyFrame(jpeg: try Data(contentsOf: folder.appending(path: "\(i).jpg"), options: .mappedIfSafe),
                                 width: e.width, height: e.height, focal: e.focal, principal: e.principal,
                                 camera: simd_double4x4(c[0], c[1], c[2], c[3]), steadiness: e.steadiness)
            if let w = e.depthWidth, let h = e.depthHeight,
               let packed = try? Data(contentsOf: folder.appending(path: "\(i).depth")),
               let raw = try? (packed as NSData).decompressed(using: .lzfse) as Data, raw.count == w * h * 2 {
                let values = raw.withUnsafeBytes { Array($0.bindMemory(to: UInt16.self)) }
                frame.depth = DepthMap(width: w, height: h, millimetres: values)
            }
            return frame
        }
    }
}
