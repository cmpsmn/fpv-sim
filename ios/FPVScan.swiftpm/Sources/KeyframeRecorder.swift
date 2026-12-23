import ARKit
import CoreImage
import UIKit

/// Keeps a photo (JPEG, 960 x 720, the sensor's landscape orientation), the LiDAR depth
/// (Float16, 256 x 192) and the camera pose whenever the camera has moved 25 cm or turned
/// 15 degrees since the last one. They colour the mesh at export, and go in the zip when
/// "Include photos" is on.
final class KeyframeRecorder {
    struct Frame: Codable {
        var index: Int
        var time: Double
        var phase: String
        var image: String
        var depth: String?
        /// Size of the full camera image the intrinsics refer to.
        var cameraWidth: Int
        var cameraHeight: Int
        var imageWidth: Int
        var imageHeight: Int
        var depthWidth: Int
        var depthHeight: Int
        /// fx, fy, cx, cy for the full camera image, pixels.
        var intrinsics: [Float]
        /// Camera to world, 16 numbers column by column (ARKit: x right, y up, looks down -z
        /// in the landscape image).
        var cameraTransform: [Float]
    }

    static let maxFrames = 700
    static let imageWidth: CGFloat = 960

    let folder: URL
    private(set) var frames: [Frame] = []
    var count: Int { frames.count }

    private var last: simd_float4x4?
    private var busy = false
    private let queue = DispatchQueue(label: "scan.keyframes", qos: .utility)
    private let ci = CIContext(options: [.cacheIntermediates: false])
    private let lock = NSLock()

    init(folder: URL) {
        self.folder = folder
        try? FileManager.default.createDirectory(at: folder.appendingPathComponent("frames"),
                                                 withIntermediateDirectories: true)
    }

    /// Called ten times a second with the current frame; true when it kept one.
    func consider(_ frame: ARFrame, phase: String, keepImages: Bool) -> Bool {
        guard !busy, frames.count < Self.maxFrames else { return false }
        guard case .normal = frame.camera.trackingState else { return false }
        let t = frame.camera.transform
        if let l = last {
            let moved = simd_distance(SIMD3(t.columns.3.x, t.columns.3.y, t.columns.3.z),
                                      SIMD3(l.columns.3.x, l.columns.3.y, l.columns.3.z))
            let a = SIMD3(t.columns.2.x, t.columns.2.y, t.columns.2.z)
            let b = SIMD3(l.columns.2.x, l.columns.2.y, l.columns.2.z)
            let turned = acos(max(-1, min(1, simd_dot(a, b))))
            if moved < 0.25 && turned < 15 * .pi / 180 { return false }
        }
        last = t
        let index = frames.count
        let name = String(format: "frames/%04d", index)
        let buffer = frame.capturedImage
        let camW = CVPixelBufferGetWidth(buffer)
        let camH = CVPixelBufferGetHeight(buffer)
        let k = frame.camera.intrinsics
        let depthMap = frame.sceneDepth?.depthMap ?? frame.smoothedSceneDepth?.depthMap
        let scale = Self.imageWidth / CGFloat(camW)
        var f = Frame(index: index, time: frame.timestamp, phase: phase, image: name + ".jpg", depth: nil,
                      cameraWidth: camW, cameraHeight: camH,
                      imageWidth: Int(CGFloat(camW) * scale), imageHeight: Int(CGFloat(camH) * scale),
                      depthWidth: 0, depthHeight: 0,
                      intrinsics: [k.columns.0.x, k.columns.1.y, k.columns.2.x, k.columns.2.y],
                      cameraTransform: (0..<4).flatMap { c in (0..<4).map { r in t[c][r] } })
        if let d = depthMap {
            f.depth = name + ".depth"
            f.depthWidth = CVPixelBufferGetWidth(d)
            f.depthHeight = CVPixelBufferGetHeight(d)
        }
        busy = true
        let folder = self.folder
        queue.async { [weak self] in
            guard let self else { return }
            let img = CIImage(cvPixelBuffer: buffer).transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            if let cs = CGColorSpace(name: CGColorSpace.sRGB),
               let jpg = self.ci.jpegRepresentation(of: img, colorSpace: cs,
                                                     options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.8]) {
                try? jpg.write(to: folder.appendingPathComponent(f.image))
            }
            if let d = depthMap, let dn = f.depth {
                try? Self.float16(d).write(to: folder.appendingPathComponent(dn))
            }
            self.lock.lock()
            self.frames.append(f)
            self.lock.unlock()
            DispatchQueue.main.async { self.busy = false }
        }
        return true
    }

    /// All frames kept so far, waiting for the ones still being written.
    func finished() -> [Frame] {
        queue.sync {}
        lock.lock()
        defer { lock.unlock() }
        return frames.sorted { $0.index < $1.index }
    }

    /// A Float32 depth map as Float16, row by row, little endian.
    static func float16(_ px: CVPixelBuffer) -> Data {
        CVPixelBufferLockBaseAddress(px, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(px, .readOnly) }
        let w = CVPixelBufferGetWidth(px)
        let h = CVPixelBufferGetHeight(px)
        let row = CVPixelBufferGetBytesPerRow(px)
        guard let base = CVPixelBufferGetBaseAddress(px) else { return Data() }
        var out = [Float16](repeating: 0, count: w * h)
        for y in 0..<h {
            let src = base.advanced(by: y * row).assumingMemoryBound(to: Float32.self)
            for x in 0..<w { out[y * w + x] = Float16(src[x]) }
        }
        return out.withUnsafeBufferPointer { Data(buffer: $0) }
    }
}
