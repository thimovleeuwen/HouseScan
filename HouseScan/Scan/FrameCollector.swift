import ARKit
import CoreImage

/// Keeps sharp, varied camera pictures while a room is being scanned.
@MainActor
final class FrameCollector {
    private(set) var frames: [KeyFrame] = []
    private var task: Task<Void, Never>?
    private let limit = 200
    nonisolated private static let context = CIContext(options: [.cacheIntermediates: false])

    func start(_ session: ARSession) {
        stop()
        frames = []
        task = Task { [weak self] in
            var previous: simd_float4x4?
            var kept: simd_float4x4?
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled, let picture = Self.picture(session) else { continue }
                let pose = picture.pose
                defer { previous = pose }
                // Turning quickly blurs the picture, and one from the same spot adds nothing.
                guard let before = previous, Self.turn(before, pose) < 0.25 else { continue }
                let motion = Double(Self.turn(before, pose) + simd_distance(before.columns.3, pose.columns.3) / 2)
                if let kept, Self.turn(kept, pose) < 0.2, simd_distance(kept.columns.3, pose.columns.3) < 0.25 { continue }
                guard var frame = await Self.encode(picture), !Task.isCancelled, let self else { continue }
                kept = pose
                frame.steadiness = 1 / (1 + 10 * motion)
                self.frames.append(frame)
                // In a long scan, thin out evenly instead of forgetting the beginning.
                if self.frames.count > self.limit {
                    self.frames = self.frames.enumerated().filter { $0.offset % 2 == 0 }.map(\.element)
                }
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }

    func clear() {
        stop()
        frames = []
    }

    private struct Picture: @unchecked Sendable {
        let buffer: CVPixelBuffer
        let pose: simd_float4x4
        let intrinsics: simd_float3x3
        let depth: DepthMap?
    }

    /// Copies what is needed, because ARKit stalls when its frames are held on to.
    private static func picture(_ session: ARSession) -> Picture? {
        guard let frame = session.currentFrame, case .normal = frame.camera.trackingState else { return nil }
        return Picture(buffer: frame.capturedImage, pose: frame.camera.transform, intrinsics: frame.camera.intrinsics,
                       depth: (frame.smoothedSceneDepth ?? frame.sceneDepth).flatMap(copy))
    }

    private static func copy(_ data: ARDepthData) -> DepthMap? {
        let map = data.depthMap
        CVPixelBufferLockBaseAddress(map, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(map, .readOnly) }
        guard CVPixelBufferGetPixelFormatType(map) == kCVPixelFormatType_DepthFloat32, let base = CVPixelBufferGetBaseAddress(map) else { return nil }
        let w = CVPixelBufferGetWidth(map), h = CVPixelBufferGetHeight(map), stride = CVPixelBufferGetBytesPerRow(map)
        var values = [UInt16](repeating: 0, count: w * h)
        for y in 0..<h {
            let row = (base + y * stride).assumingMemoryBound(to: Float32.self)
            for x in 0..<w where row[x].isFinite && row[x] > 0 && row[x] < 20 { values[y * w + x] = UInt16(row[x] * 1000) }
        }
        // Leave out what the LiDAR itself calls unreliable.
        if let sure = data.confidenceMap, CVPixelBufferGetWidth(sure) == w, CVPixelBufferGetHeight(sure) == h {
            CVPixelBufferLockBaseAddress(sure, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(sure, .readOnly) }
            if let base = CVPixelBufferGetBaseAddress(sure) {
                let stride = CVPixelBufferGetBytesPerRow(sure)
                for y in 0..<h {
                    let row = (base + y * stride).assumingMemoryBound(to: UInt8.self)
                    for x in 0..<w where Int(row[x]) < ARConfidenceLevel.medium.rawValue { values[y * w + x] = 0 }
                }
            }
        }
        return DepthMap(width: w, height: h, millimetres: values)
    }

    private static func turn(_ a: simd_float4x4, _ b: simd_float4x4) -> Float {
        acos(min(1, max(-1, simd_dot(simd_normalize(a.columns.2), simd_normalize(b.columns.2)))))
    }

    nonisolated private static func encode(_ picture: Picture) async -> KeyFrame? {
        let image = CIImage(cvPixelBuffer: picture.buffer)
        let scale = min(1, 1280 / image.extent.width)
        let small = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let jpeg = context.jpegRepresentation(of: small, colorSpace: space,
                  options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.8]) else { return nil }
        let k = picture.intrinsics, s = Double(scale), m = picture.pose
        func wide(_ c: simd_float4) -> SIMD4<Double> { SIMD4(Double(c.x), Double(c.y), Double(c.z), Double(c.w)) }
        return KeyFrame(jpeg: jpeg, width: image.extent.width * scale, height: image.extent.height * scale,
                        focal: SIMD2(Double(k[0][0]) * s, Double(k[1][1]) * s),
                        principal: SIMD2(Double(k[2][0]) * s, Double(k[2][1]) * s),
                        camera: simd_double4x4(wide(m.columns.0), wide(m.columns.1), wide(m.columns.2), wide(m.columns.3)),
                        depth: picture.depth)
    }
}
