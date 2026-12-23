import SwiftUI
import RealityKit
import ARKit
import RoomPlan

/// The scanning screen: camera view with the scanned mesh and RoomPlan's pieces drawn over
/// it, the live plan of what has been scanned, and the buttons for the two passes.
struct ScanView: View {
    @StateObject var session: ScanSession
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            ScanARView(session: session)
                .ignoresSafeArea()
            VStack(spacing: 10) {
                header
                Spacer()
                PlanView(room: session.room, coverage: session.coverage, camera: session.cameraPlan)
                    .frame(height: 230)
                    .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 14))
                controls
            }
            .padding()
            if case .finishing = session.phase {
                finishing
            }
        }
        .onAppear { session.start() }
        .statusBarHidden()
    }

    private var header: some View {
        VStack(spacing: 4) {
            HStack {
                Button {
                    session.cancel()
                    dismiss()
                } label: {
                    Image(systemName: "xmark").padding(8)
                }
                Spacer()
                Text(title).font(.headline)
                Spacer()
                Text("\(session.photos) photos").font(.caption).monospacedDigit()
            }
            if !session.instruction.isEmpty {
                Text(session.instruction)
                    .font(.callout)
                    .multilineTextAlignment(.center)
            }
            if session.phase == .detail || session.phase == .room {
                legend
            }
        }
        .foregroundStyle(.white)
        .padding(10)
        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 14))
    }

    private var legend: some View {
        let objs = session.room?.objects ?? []
        let done = objs.filter { (session.coverage.objects[$0.identifier] ?? 0) > 0.8 }.count
        return Text("\(session.room?.walls.count ?? 0) walls, \(objs.count) pieces, \(done) close up")
            .font(.caption)
            .foregroundStyle(.white.opacity(0.85))
    }

    private var title: String {
        switch session.phase {
        case .ready: return "Starting"
        case .room: return "1. Room"
        case .detail: return "2. Details"
        case .finishing: return "Saving"
        case .done: return "Done"
        case .failed: return "Failed"
        }
    }

    @ViewBuilder private var controls: some View {
        switch session.phase {
        case .room:
            Button("Room done, scan details") { session.finishRoom() }
                .buttonStyle(.borderedProminent)
        case .detail:
            Button("Finish scan") { session.finish() }
                .buttonStyle(.borderedProminent)
        case .done:
            HStack {
                if let zip = session.zip {
                    ShareLink(item: zip) {
                        Label("Send to Mac", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(.borderedProminent)
                }
                Button("Close") { dismiss() }
                    .buttonStyle(.bordered)
            }
        case .failed(let msg):
            VStack {
                Text(msg).foregroundStyle(.red)
                Button("Close") { dismiss() }.buttonStyle(.bordered)
            }
            .padding()
            .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 12))
        default:
            EmptyView()
        }
    }

    private var finishing: some View {
        VStack(spacing: 12) {
            ProgressView(value: session.progress)
            Text(session.progressText).font(.callout)
        }
        .padding(24)
        .frame(maxWidth: 300)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
    }
}

/// Camera view: RealityKit's view of the shared session. The LiDAR mesh is drawn as a
/// wireframe where it has been scanned, RoomPlan's walls and openings as tinted panels and
/// its furniture as boxes that turn from orange to green once they are covered close up.
struct ScanARView: UIViewRepresentable {
    @ObservedObject var session: ScanSession

    func makeUIView(context: Context) -> ARView {
        let v = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)
        v.session = session.arSession
        v.debugOptions.insert(.showSceneUnderstanding)
        v.renderOptions.insert(.disableMotionBlur)
        v.scene.addAnchor(context.coordinator.root)
        return v
    }

    func updateUIView(_ v: ARView, context: Context) {
        context.coordinator.update(room: session.room, coverage: session.coverage)
    }

    func makeCoordinator() -> Overlay { Overlay() }

    final class Overlay {
        let root = AnchorEntity(world: .zero)
        private var shown: [UUID: (ModelEntity, SIMD3<Float>, Int)] = [:]

        func update(room: CapturedRoom?, coverage: Coverage) {
            guard let room else { return }
            var seen = Set<UUID>()
            func put(_ id: UUID, _ size: SIMD3<Float>, _ xf: simd_float4x4, _ tint: UIColor, _ opacity: Float) {
                seen.insert(id)
                let key = Int(opacity * 10)
                if let old = shown[id], old.1 == size, old.2 == key {
                    old.0.transform = Transform(matrix: xf)
                    return
                }
                shown[id]?.0.removeFromParent()
                var m = UnlitMaterial(color: tint)
                m.blending = .transparent(opacity: .init(scale: opacity))
                let e = ModelEntity(mesh: .generateBox(size: size), materials: [m])
                e.transform = Transform(matrix: xf)
                root.addChild(e)
                shown[id] = (e, size, key)
            }
            for w in room.walls {
                put(w.identifier, SIMD3(w.dimensions.x, w.dimensions.y, 0.01), w.transform, .systemBlue, 0.12)
            }
            for o in room.doors + room.windows + room.openings {
                put(o.identifier, SIMD3(o.dimensions.x, o.dimensions.y, 0.03), o.transform, .systemTeal, 0.3)
            }
            for o in room.objects {
                let c = coverage.objects[o.identifier] ?? 0
                put(o.identifier, o.dimensions, o.transform,
                    c > 0.8 ? .systemGreen : .systemOrange, c > 0.8 ? 0.15 : 0.3)
            }
            for (id, v) in shown where !seen.contains(id) {
                v.0.removeFromParent()
                shown[id] = nil
            }
        }
    }
}

/// Live floor plan of what has been scanned: mesh coverage as grey cells (lighter where
/// something stands higher), walls, doors and windows, the furniture with its name, and
/// where you are standing.
struct PlanView: View {
    let room: CapturedRoom?
    let coverage: Coverage
    let camera: SIMD3<Float>

    var body: some View {
        Canvas { ctx, size in
            var lo = SIMD2<Float>(camera.x - 1.5, camera.y - 1.5)
            var hi = SIMD2<Float>(camera.x + 1.5, camera.y + 1.5)
            for k in coverage.cells.keys {
                let p = SIMD2<Float>(Float(k.x), Float(k.y)) * Coverage.cell
                lo = simd_min(lo, p)
                hi = simd_max(hi, p + Coverage.cell)
            }
            if let room {
                for w in room.walls {
                    for e in Self.ends(w.transform, w.dimensions.x) {
                        lo = simd_min(lo, e)
                        hi = simd_max(hi, e)
                    }
                }
            }
            let span = max(hi.x - lo.x, hi.y - lo.y, 2)
            let scale = CGFloat(min(Float(size.width), Float(size.height)) / span) * 0.92
            let mid = (lo + hi) / 2
            func pt(_ p: SIMD2<Float>) -> CGPoint {
                CGPoint(x: size.width / 2 + CGFloat(p.x - mid.x) * scale,
                        y: size.height / 2 + CGFloat(p.y - mid.y) * scale)
            }
            // Mesh coverage.
            let floorY = coverage.cells.values.min() ?? 0
            let cs = CGFloat(Coverage.cell) * scale + 0.5
            for (k, top) in coverage.cells {
                let p = pt(SIMD2(Float(k.x), Float(k.y)) * Coverage.cell)
                let h = Double(min(1, max(0, (top - floorY) / 1.2)))
                ctx.fill(Path(CGRect(x: p.x, y: p.y, width: cs, height: cs)),
                         with: .color(Color(white: 0.35 + 0.45 * h).opacity(0.8)))
            }
            guard let room else { return }
            for o in room.objects {
                let c = coverage.objects[o.identifier] ?? 0
                let path = Self.footprint(o.transform, o.dimensions, pt)
                ctx.fill(path, with: .color((c > 0.8 ? Color.green : Color.orange).opacity(0.25 + 0.3 * Double(c))))
                ctx.stroke(path, with: .color(c > 0.8 ? .green : .orange), lineWidth: 1)
                let at = pt(SIMD2(o.transform.columns.3.x, o.transform.columns.3.z))
                ctx.draw(Text(Self.name(o.category)).font(.system(size: 9)).foregroundColor(.white), at: at)
            }
            for w in room.walls {
                let e = Self.ends(w.transform, w.dimensions.x)
                var p = Path()
                p.move(to: pt(e[0]))
                p.addLine(to: pt(e[1]))
                ctx.stroke(p, with: .color(.white), lineWidth: 3)
            }
            for (list, col) in [(room.doors, Color.orange), (room.windows, Color.cyan), (room.openings, Color.gray)] {
                for o in list {
                    let e = Self.ends(o.transform, o.dimensions.x)
                    var p = Path()
                    p.move(to: pt(e[0]))
                    p.addLine(to: pt(e[1]))
                    ctx.stroke(p, with: .color(col), lineWidth: 4)
                }
            }
            // You: a dot with the view direction.
            let me = pt(SIMD2(camera.x, camera.y))
            let a = CGFloat(camera.z)
            var cone = Path()
            cone.move(to: me)
            cone.addLine(to: CGPoint(x: me.x + 18 * sin(a - 0.4), y: me.y - 18 * cos(a - 0.4)))
            cone.addLine(to: CGPoint(x: me.x + 18 * sin(a + 0.4), y: me.y - 18 * cos(a + 0.4)))
            cone.closeSubpath()
            ctx.fill(cone, with: .color(.yellow.opacity(0.5)))
            ctx.fill(Path(ellipseIn: CGRect(x: me.x - 4, y: me.y - 4, width: 8, height: 8)), with: .color(.yellow))
        }
        .padding(6)
    }

    static func ends(_ t: simd_float4x4, _ length: Float) -> [SIMD2<Float>] {
        let c = SIMD2(t.columns.3.x, t.columns.3.z)
        var d = SIMD2(t.columns.0.x, t.columns.0.z)
        if simd_length(d) > 1e-4 { d = simd_normalize(d) }
        return [c - d * length / 2, c + d * length / 2]
    }

    static func footprint(_ t: simd_float4x4, _ dim: SIMD3<Float>, _ pt: (SIMD2<Float>) -> CGPoint) -> Path {
        var p = Path()
        let corners: [SIMD4<Float>] = [[-1, 0, -1, 1], [1, 0, -1, 1], [1, 0, 1, 1], [-1, 0, 1, 1]]
        for (i, c) in corners.enumerated() {
            let w = t * SIMD4(c.x * dim.x / 2, 0, c.z * dim.z / 2, 1)
            if i == 0 { p.move(to: pt(SIMD2(w.x, w.z))) } else { p.addLine(to: pt(SIMD2(w.x, w.z))) }
        }
        p.closeSubpath()
        return p
    }

    static func name(_ c: CapturedRoom.Object.Category) -> String {
        String(describing: c)
    }
}
