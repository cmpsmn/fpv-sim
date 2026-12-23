import ARKit
import RoomPlan
import Combine

/// One scan from start to zip. Owns the AR session that RoomPlan, the LiDAR mesh, the
/// photo recorder and the camera view all share, so everything is in one world frame
/// (ARKit's: metres, y up), the frame room.json, mesh.ply and frames.json are written in.
final class ScanSession: NSObject, ObservableObject, RoomCaptureSessionDelegate {
    enum Phase: Equatable {
        case ready, room, detail, finishing, done, failed(String)
    }

    @Published var phase: Phase = .ready
    /// RoomPlan's room as it stands now (walls, openings, furniture boxes).
    @Published var room: CapturedRoom?
    @Published var instruction = ""
    @Published var photos = 0
    @Published var coverage = Coverage()
    /// Camera position and heading on the plan (x, z; heading of the view direction).
    @Published var cameraPlan = SIMD3<Float>(0, 0, 0)
    @Published var progressText = ""
    @Published var progress: Double = 0
    @Published var zip: URL?

    let arSession = ARSession()
    let folder: URL
    let meshDuringRoom: Bool
    let includePhotos: Bool

    private var capture: RoomCaptureSession?
    /// The mesh as it stood at the end of the room pass: switching to the detail pass can
    /// drop it, so it is kept and joined with the detail pass's at the end.
    private var roomPassMesh: [ARMeshAnchor] = []
    private var roomData: CapturedRoomData?
    private var recorder: KeyframeRecorder
    private var ticker: Timer?
    private var coverageBusy = false
    private var lastCoverage = Date.distantPast
    private let work = DispatchQueue(label: "scan.coverage", qos: .utility)

    init(folder: URL, meshDuringRoom: Bool, includePhotos: Bool) {
        self.folder = folder
        self.meshDuringRoom = meshDuringRoom
        self.includePhotos = includePhotos
        self.recorder = KeyframeRecorder(folder: folder)
        super.init()
    }

    /// World tracking with the LiDAR mesh (with surface classes) and depth.
    static func detailConfiguration() -> ARWorldTrackingConfiguration {
        let c = ARWorldTrackingConfiguration()
        if ARWorldTrackingConfiguration.supportsSceneReconstruction(.meshWithClassification) {
            c.sceneReconstruction = .meshWithClassification
        } else if ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) {
            c.sceneReconstruction = .mesh
        }
        if ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) {
            c.frameSemantics.insert(.sceneDepth)
        }
        c.worldAlignment = .gravity
        return c
    }

    // MARK: - Phases

    func start() {
        guard phase == .ready else { return }
        let cap = RoomCaptureSession(arSession: arSession)
        cap.delegate = self
        capture = cap
        var cfg = RoomCaptureSession.Configuration()
        cfg.isCoachingEnabled = true
        cap.run(configuration: cfg)
        phase = .room
        startTicker()
    }

    /// Room pass done: RoomPlan stops, the AR session keeps running (same world frame) and
    /// the detail pass starts.
    func finishRoom() {
        guard phase == .room else { return }
        roomPassMesh = arSession.currentFrame?.anchors.compactMap { $0 as? ARMeshAnchor } ?? []
        capture?.stop(pauseARSession: false)
        arSession.run(Self.detailConfiguration(), options: [])
        phase = .detail
        instruction = "Walk slowly round each piece of furniture and the things on the floor and tables. Get low for chair and table legs."
    }

    func finish() {
        guard phase == .detail || phase == .room else { return }
        if phase == .room {
            capture?.stop(pauseARSession: false)
        }
        ticker?.invalidate()
        ticker = nil
        var anchors = arSession.currentFrame?.anchors.compactMap { $0 as? ARMeshAnchor } ?? []
        // Room-pass pieces the detail pass no longer has (rooms not walked again). A piece
        // the detail pass rebuilt under a new name sits where one of its own does: skip it.
        anchors += Self.roomPassOnly(roomPassMesh, detail: anchors)
        phase = .finishing
        progressText = "Waiting for the room"
        let data = roomData
        let live = room
        Task.detached(priority: .userInitiated) { [self] in
            // RoomPlan hands over its data a moment after stop().
            var rd = data
            for _ in 0..<50 where rd == nil {
                try? await Task.sleep(nanoseconds: 100_000_000)
                rd = await MainActor.run { self.roomData }
            }
            await MainActor.run { self.arSession.pause() }
            do {
                let url = try await BundleWriter.write(
                    folder: folder, roomData: rd, liveRoom: live, anchors: anchors,
                    recorder: recorder, includePhotos: includePhotos
                ) { text, p in
                    DispatchQueue.main.async {
                        self.progressText = text
                        self.progress = p
                    }
                }
                await MainActor.run {
                    self.zip = url
                    self.phase = .done
                }
            } catch {
                await MainActor.run { self.phase = .failed(error.localizedDescription) }
            }
        }
    }

    /// The room-pass mesh pieces that the detail pass has neither kept (same identifier) nor
    /// rebuilt (a piece of its own within a metre).
    static func roomPassOnly(_ room: [ARMeshAnchor], detail: [ARMeshAnchor]) -> [ARMeshAnchor] {
        let ids = Set(detail.map { $0.identifier })
        let centres = detail.map { SIMD3($0.transform.columns.3.x, $0.transform.columns.3.y, $0.transform.columns.3.z) }
        return room.filter { a in
            if ids.contains(a.identifier) { return false }
            let c = SIMD3(a.transform.columns.3.x, a.transform.columns.3.y, a.transform.columns.3.z)
            return !centres.contains { simd_distance($0, c) < 1.0 }
        }
    }

    func cancel() {
        ticker?.invalidate()
        ticker = nil
        capture?.stop()
        arSession.pause()
        if zip == nil {
            try? FileManager.default.removeItem(at: folder)
        }
    }

    // MARK: - RoomCaptureSessionDelegate

    func captureSession(_ session: RoomCaptureSession, didStartWith configuration: RoomCaptureSession.Configuration) {
        // RoomPlan runs its own configuration; run ours over it (no reset, so tracking
        // and RoomPlan carry on) to get the LiDAR mesh and depth during the room pass too.
        if meshDuringRoom {
            DispatchQueue.main.async {
                self.arSession.run(Self.detailConfiguration(), options: [])
            }
        }
    }

    func captureSession(_ session: RoomCaptureSession, didUpdate room: CapturedRoom) {
        DispatchQueue.main.async { self.room = room }
    }

    func captureSession(_ session: RoomCaptureSession, didProvide instruction: RoomCaptureSession.Instruction) {
        let text: String
        switch instruction {
        case .moveCloseToWall: text = "Move closer to the wall"
        case .moveAwayFromWall: text = "Move away from the wall"
        case .slowDown: text = "Slow down"
        case .turnOnLight: text = "Turn on more light"
        case .lowTexture: text = "Point at something with more detail"
        case .normal: text = "Scan the walls, then the furniture"
        @unknown default: text = ""
        }
        DispatchQueue.main.async {
            if self.phase == .room { self.instruction = text }
        }
    }

    func captureSession(_ session: RoomCaptureSession, didEndWith data: CapturedRoomData, error: Error?) {
        DispatchQueue.main.async { self.roomData = data }
    }

    // MARK: - Live updates: photos, camera on the plan, what has been scanned

    private func startTicker() {
        ticker = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            self?.tick()
        }
    }

    private func tick() {
        guard let frame = arSession.currentFrame else { return }
        let t = frame.camera.transform
        let fwd = -SIMD3<Float>(t.columns.2.x, t.columns.2.y, t.columns.2.z)
        cameraPlan = SIMD3(t.columns.3.x, t.columns.3.z, atan2(fwd.x, -fwd.z))
        if recorder.consider(frame, phase: phase == .room ? "room" : "detail", keepImages: true) {
            photos = recorder.count
        }
        if Date().timeIntervalSince(lastCoverage) > 1.0 && !coverageBusy {
            lastCoverage = Date()
            coverageBusy = true
            var anchors = frame.anchors.compactMap { $0 as? ARMeshAnchor }
            anchors += Self.roomPassOnly(roomPassMesh, detail: anchors)
            let objects = room?.objects ?? []
            work.async { [weak self] in
                let c = Coverage.compute(anchors: anchors, objects: objects)
                DispatchQueue.main.async {
                    self?.coverage = c
                    self?.coverageBusy = false
                }
            }
        }
    }
}

/// What the LiDAR mesh has covered so far: floor plan cells with their highest point, and
/// for each RoomPlan piece how well its box is covered by mesh (0...1).
struct Coverage {
    static let cell: Float = 0.1
    var cells: [SIMD2<Int32>: Float] = [:]
    var objects: [UUID: Float] = [:]
    var vertices = 0

    static func compute(anchors: [ARMeshAnchor], objects: [CapturedRoom.Object]) -> Coverage {
        var c = Coverage()
        let boxes = objects.map { ($0.identifier, $0.transform.inverse, $0.dimensions / 2 + 0.05) }
        var hits = [UUID: Int]()
        for a in anchors {
            let g = a.geometry.vertices
            let base = g.buffer.contents().advanced(by: g.offset)
            c.vertices += g.count
            for i in 0..<g.count {
                let p = base.advanced(by: g.stride * i).assumingMemoryBound(to: Float.self)
                let w = a.transform * SIMD4<Float>(p[0], p[1], p[2], 1)
                let key = SIMD2<Int32>(Int32((w.x / cell).rounded(.down)), Int32((w.z / cell).rounded(.down)))
                c.cells[key] = max(c.cells[key] ?? -10, w.y)
                for (id, inv, half) in boxes {
                    let l = inv * w
                    if abs(l.x) <= half.x && abs(l.y) <= half.y && abs(l.z) <= half.z {
                        hits[id, default: 0] += 1
                    }
                }
            }
        }
        // About 300 mesh vertices per square metre of furniture surface when close up.
        for o in objects {
            let d = o.dimensions
            let area = 2 * (d.x * d.z + d.x * d.y + d.y * d.z)
            let want = max(40, area * 300)
            c.objects[o.identifier] = min(1, Float(hits[o.identifier] ?? 0) / want)
        }
        return c
    }
}
