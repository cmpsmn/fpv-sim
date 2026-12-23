import ARKit
import RoomPlan
import ImageIO
import UIKit

/// The zip's manifest, scan.json.
struct ScanManifest: Codable {
    var format = "fpvscan"
    var version = 1
    var app = "FPV Scan 1.0"
    var device: String
    var created: String
    /// ARKit's world frame: metres, y up (gravity), right handed; heading and origin are
    /// wherever the scan began. room.json, mesh.ply and frames.json all use it.
    var frame = "arkit-world"
    var room: String?
    var mesh: String?
    var frames: String
    var objectCount: Int
    var meshVertices: Int
    var meshFaces: Int
    var frameCount: Int
    var photosIncluded: Bool
    /// mesh.ply's per-face classification values (ARMeshClassification).
    var classes = ["none", "wall", "floor", "ceiling", "table", "seat", "window", "door"]
}

enum BundleWriter {
    enum Failure: LocalizedError {
        case nothing
        var errorDescription: String? { "Nothing was scanned." }
    }

    /// Writes scan.json, room.json, mesh.ply and frames.json into `folder` and zips it next
    /// to the folder. Returns the zip.
    static func write(folder: URL, roomData: CapturedRoomData?, liveRoom: CapturedRoom?,
                      anchors: [ARMeshAnchor], recorder: KeyframeRecorder, includePhotos: Bool,
                      progress: @escaping (String, Double) -> Void) async throws -> URL {
        let fm = FileManager.default
        // 1. The room: RoomPlan's final model, tidied (straight walls, upright boxes).
        progress("Building the room", 0.05)
        var room = liveRoom
        if let rd = roomData {
            if let r = try? await RoomBuilder(options: [.beautifyObjects]).capturedRoom(from: rd) {
                room = r
            }
        }
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let room {
            try enc.encode(room).write(to: folder.appendingPathComponent("room.json"))
            try? room.export(to: folder.appendingPathComponent("room.usdz"), exportOptions: .parametric)
        }

        // 2. The LiDAR mesh, coloured from the photos.
        progress("Joining the mesh", 0.15)
        let frames = recorder.finished()
        var mesh = MeshExporter.collect(anchors)
        if room == nil && mesh.faceCount == 0 { throw Failure.nothing }
        if mesh.faceCount > 0 {
            MeshExporter.colour(&mesh, frames: frames, folder: folder) { p in
                progress("Colouring the mesh from \(frames.count) photos", 0.2 + 0.65 * p)
            }
            progress("Writing the mesh", 0.88)
            try MeshExporter.ply(mesh).write(to: folder.appendingPathComponent("mesh.ply"))
        }
        try enc.encode(frames).write(to: folder.appendingPathComponent("frames.json"))

        let iso = ISO8601DateFormatter()
        let manifest = ScanManifest(device: UIDevice.current.model + " " + UIDevice.current.systemVersion,
                                    created: iso.string(from: Date()),
                                    room: room == nil ? nil : "room.json",
                                    mesh: mesh.faceCount > 0 ? "mesh.ply" : nil,
                                    frames: "frames.json",
                                    objectCount: room?.objects.count ?? 0,
                                    meshVertices: mesh.positions.count, meshFaces: mesh.faceCount,
                                    frameCount: frames.count, photosIncluded: includePhotos)
        try enc.encode(manifest).write(to: folder.appendingPathComponent("scan.json"))

        // 3. The zip: everything but the photos, unless they are wanted.
        progress("Packing the zip", 0.92)
        let pack = fm.temporaryDirectory.appendingPathComponent(folder.lastPathComponent, isDirectory: true)
        try? fm.removeItem(at: pack)
        try fm.createDirectory(at: pack, withIntermediateDirectories: true)
        for name in ["scan.json", "room.json", "mesh.ply", "frames.json"] {
            let src = folder.appendingPathComponent(name)
            if fm.fileExists(atPath: src.path) {
                try fm.copyItem(at: src, to: pack.appendingPathComponent(name))
            }
        }
        if includePhotos {
            try fm.copyItem(at: folder.appendingPathComponent("frames"), to: pack.appendingPathComponent("frames"))
        }
        let zip = folder.deletingLastPathComponent().appendingPathComponent(folder.lastPathComponent + ".zip")
        try? fm.removeItem(at: zip)
        try zipFolder(pack, to: zip)
        try? fm.removeItem(at: pack)
        progress("Done", 1)
        return zip
    }

    /// Zips a folder with the system's own zipper (the file coordinator's "for uploading").
    static func zipFolder(_ dir: URL, to out: URL) throws {
        var coordError: NSError?
        var copyError: Error?
        NSFileCoordinator().coordinate(readingItemAt: dir, options: [.forUploading], error: &coordError) { tmp in
            do { try FileManager.default.copyItem(at: tmp, to: out) } catch { copyError = error }
        }
        if let e = coordError ?? copyError { throw e }
    }
}

/// The LiDAR mesh in world space: ARKit hands it over in pieces (mesh anchors), each in
/// its own frame.
struct WorldMesh {
    var positions: [SIMD3<Float>] = []
    var normals: [SIMD3<Float>] = []
    var colours: [SIMD3<UInt8>] = []
    var faces: [UInt32] = []
    var classes: [UInt8] = []
    var faceCount: Int { faces.count / 3 }
}

enum MeshExporter {
    static func collect(_ anchors: [ARMeshAnchor]) -> WorldMesh {
        var m = WorldMesh()
        for a in anchors {
            let g = a.geometry
            let base = UInt32(m.positions.count)
            let xf = a.transform
            let rot = simd_float3x3(SIMD3(xf.columns.0.x, xf.columns.0.y, xf.columns.0.z),
                                    SIMD3(xf.columns.1.x, xf.columns.1.y, xf.columns.1.z),
                                    SIMD3(xf.columns.2.x, xf.columns.2.y, xf.columns.2.z))
            let vs = g.vertices
            let vp = vs.buffer.contents().advanced(by: vs.offset)
            let ns = g.normals
            let np = ns.buffer.contents().advanced(by: ns.offset)
            for i in 0..<vs.count {
                let p = vp.advanced(by: vs.stride * i).assumingMemoryBound(to: Float.self)
                let w = xf * SIMD4(p[0], p[1], p[2], 1)
                m.positions.append(SIMD3(w.x, w.y, w.z))
                if i < ns.count {
                    let n = np.advanced(by: ns.stride * i).assumingMemoryBound(to: Float.self)
                    m.normals.append(simd_normalize(rot * SIMD3(n[0], n[1], n[2])))
                } else {
                    m.normals.append(SIMD3(0, 1, 0))
                }
            }
            let fs = g.faces
            let fp = fs.buffer.contents()
            let cls = g.classification
            for f in 0..<fs.count {
                for j in 0..<3 {
                    let at = fp.advanced(by: (f * 3 + j) * fs.bytesPerIndex)
                    let idx = fs.bytesPerIndex == 4
                        ? at.assumingMemoryBound(to: UInt32.self).pointee
                        : UInt32(at.assumingMemoryBound(to: UInt16.self).pointee)
                    m.faces.append(base + idx)
                }
                var c: UInt8 = 0
                if let cls, f < cls.count {
                    c = cls.buffer.contents().advanced(by: cls.offset + cls.stride * f)
                        .assumingMemoryBound(to: UInt8.self).pointee
                }
                m.classes.append(c)
            }
        }
        m.colours = Array(repeating: SIMD3(150, 150, 150), count: m.positions.count)
        return m
    }

    /// Colours each vertex with the weighted mean of the photos that see it: weight by how
    /// squarely and how closely the camera looks at it, skipping photos where the depth map
    /// says something else stands in front.
    static func colour(_ m: inout WorldMesh, frames: [KeyframeRecorder.Frame], folder: URL,
                       progress: (Double) -> Void) {
        let n = m.positions.count
        var sum = [SIMD3<Float>](repeating: .zero, count: n)
        var weight = [Float](repeating: 0, count: n)
        // At most 300 photos, spread over the scan.
        let step = max(1, frames.count / 300)
        let used = stride(from: 0, to: frames.count, by: step).map { frames[$0] }
        for (fi, f) in used.enumerated() {
            progress(Double(fi) / Double(max(1, used.count)))
            guard let img = loadRGBA(folder.appendingPathComponent(f.image), maxSide: 480) else { continue }
            let depth = f.depth.flatMap { loadDepth(folder.appendingPathComponent($0), f.depthWidth, f.depthHeight) }
            let t = f.cameraTransform
            let toWorld = simd_float4x4(SIMD4(t[0], t[1], t[2], t[3]), SIMD4(t[4], t[5], t[6], t[7]),
                                        SIMD4(t[8], t[9], t[10], t[11]), SIMD4(t[12], t[13], t[14], t[15]))
            let view = toWorld.inverse
            let eye = SIMD3(t[12], t[13], t[14])
            let fx = f.intrinsics[0], fy = f.intrinsics[1], cx = f.intrinsics[2], cy = f.intrinsics[3]
            let cw = Float(f.cameraWidth), ch = Float(f.cameraHeight)
            let sx = Float(img.width) / cw, sy = Float(img.height) / ch
            img.bytes.withUnsafeBufferPointer { px in
                for i in 0..<n {
                    let p = m.positions[i]
                    let c = view * SIMD4(p.x, p.y, p.z, 1)
                    let dist = -c.z
                    if dist < 0.15 || dist > 5 { continue }
                    let u = fx * c.x / dist + cx
                    let v = cy - fy * c.y / dist
                    if u < 2 || v < 2 || u > cw - 3 || v > ch - 3 { continue }
                    if let depth {
                        let dx = min(depth.w - 1, Int(u / cw * Float(depth.w)))
                        let dy = min(depth.h - 1, Int(v / ch * Float(depth.h)))
                        let d = depth.values[dy * depth.w + dx]
                        if abs(d - dist) > 0.05 + 0.03 * dist { continue }
                    }
                    let toEye = simd_normalize(eye - p)
                    let facing = simd_dot(m.normals[i], toEye)
                    if facing < 0.15 { continue }
                    // Less weight near the image edge (vignetting, motion blur).
                    let edge = min(u / cw, 1 - u / cw, v / ch, 1 - v / ch) * 4
                    let w = facing * min(1, edge) / (dist * dist + 0.2)
                    let ix = min(img.width - 1, Int(u * sx))
                    let iy = min(img.height - 1, Int(v * sy))
                    let o = (iy * img.width + ix) * 4
                    sum[i] += SIMD3(Float(px[o]), Float(px[o + 1]), Float(px[o + 2])) * w
                    weight[i] += w
                }
            }
        }
        for i in 0..<n where weight[i] > 0 {
            let c = simd_clamp(sum[i] / weight[i], SIMD3(repeating: 0), SIMD3(repeating: 255))
            m.colours[i] = SIMD3(UInt8(c.x), UInt8(c.y), UInt8(c.z))
        }
        progress(1)
    }

    struct RGBA {
        var width: Int
        var height: Int
        var bytes: [UInt8]
    }

    static func loadRGBA(_ url: URL, maxSide: Int) -> RGBA? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                     kCGImageSourceThumbnailMaxPixelSize: maxSide]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        let w = cg.width, h = cg.height
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let ok = bytes.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return ok ? RGBA(width: w, height: h, bytes: bytes) : nil
    }

    static func loadDepth(_ url: URL, _ w: Int, _ h: Int) -> (w: Int, h: Int, values: [Float])? {
        guard w > 0, h > 0, let data = try? Data(contentsOf: url), data.count == w * h * 2 else { return nil }
        let values = data.withUnsafeBytes { raw in
            raw.bindMemory(to: Float16.self).map { Float($0) }
        }
        return (w, h, values)
    }

    /// Binary little-endian PLY: vertices (x y z, nx ny nz as float, red green blue as
    /// uchar), faces (a uchar count of 3, three uint indices, a uchar classification).
    static func ply(_ m: WorldMesh) -> Data {
        var d = Data()
        let header = """
        ply
        format binary_little_endian 1.0
        comment FPV Scan LiDAR mesh, ARKit world frame, metres, y up
        element vertex \(m.positions.count)
        property float x
        property float y
        property float z
        property float nx
        property float ny
        property float nz
        property uchar red
        property uchar green
        property uchar blue
        element face \(m.faceCount)
        property list uchar uint vertex_indices
        property uchar classification
        end_header

        """
        d.append(header.data(using: .ascii)!)
        d.reserveCapacity(d.count + m.positions.count * 27 + m.faceCount * 14)
        func put<T>(_ v: T) {
            var x = v
            withUnsafeBytes(of: &x) { d.append(contentsOf: $0) }
        }
        for i in 0..<m.positions.count {
            let p = m.positions[i], n = m.normals[i], c = m.colours[i]
            put(p.x.bitPattern.littleEndian); put(p.y.bitPattern.littleEndian); put(p.z.bitPattern.littleEndian)
            put(n.x.bitPattern.littleEndian); put(n.y.bitPattern.littleEndian); put(n.z.bitPattern.littleEndian)
            put(c.x); put(c.y); put(c.z)
        }
        for f in 0..<m.faceCount {
            put(UInt8(3))
            put(m.faces[f * 3].littleEndian); put(m.faces[f * 3 + 1].littleEndian); put(m.faces[f * 3 + 2].littleEndian)
            put(m.classes[f])
        }
        return d
    }
}
