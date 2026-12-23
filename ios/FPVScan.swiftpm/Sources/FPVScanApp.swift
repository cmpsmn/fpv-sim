import SwiftUI
import RoomPlan

// FPV Scan: walks you through two passes of a room with the LiDAR camera and exports one
// zip the simulator's map editor imports (Import…, then pick the zip).
//
//  1. Room pass: Apple's RoomPlan finds walls, doors, windows and furniture boxes. The
//     camera view shows them as they are found, and the plan at the bottom fills in.
//  2. Detail pass: walk round the furniture and the things lying around, close up. The
//     LiDAR mesh and photos from this pass are what the simulator fits its models to.
//
// The zip holds (see BundleWriter): scan.json, room.json (RoomPlan's CapturedRoom),
// mesh.ply (the coloured LiDAR mesh), frames.json (camera poses), and the photos and
// depth maps when "Include photos" is on.

@main
struct FPVScanApp: App {
    @StateObject private var store = ScanStore()

    var body: some Scene {
        WindowGroup {
            HomeView()
                .environmentObject(store)
        }
    }
}

struct HomeView: View {
    @EnvironmentObject var store: ScanStore
    @State private var scanning = false
    @AppStorage("meshDuringRoom") private var meshDuringRoom = true
    @AppStorage("includePhotos") private var includePhotos = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        scanning = true
                    } label: {
                        Label("New scan", systemImage: "viewfinder")
                            .font(.headline)
                    }
                    .disabled(!RoomCaptureSession.isSupported)
                    if !RoomCaptureSession.isSupported {
                        Text("This device has no LiDAR scanner. Room scans need an iPhone Pro or iPad Pro with LiDAR.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                Section("Scans") {
                    if store.scans.isEmpty {
                        Text("No scans yet.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(store.scans) { scan in
                        ScanRow(scan: scan)
                    }
                    .onDelete { idx in
                        for i in idx { store.delete(store.scans[i]) }
                    }
                }
                Section {
                    Toggle("Record the mesh during the room pass", isOn: $meshDuringRoom)
                    Toggle("Include photos in the export", isOn: $includePhotos)
                } header: {
                    Text("Settings")
                } footer: {
                    Text("Send a scan to your Mac with AirDrop, then open the simulator's map editor (key E) and use Import… on the zip. Photos make the zip much bigger; the simulator only needs them to re-colour a scan later.")
                }
            }
            .navigationTitle("FPV Scan")
            .fullScreenCover(isPresented: $scanning, onDismiss: { store.reload() }) {
                ScanView(session: ScanSession(folder: store.newScanFolder(),
                                              meshDuringRoom: meshDuringRoom,
                                              includePhotos: includePhotos))
            }
            .onAppear { store.reload() }
        }
    }
}

struct ScanRow: View {
    let scan: ScanStore.Scan

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(scan.title).font(.body)
                Text(scan.summary).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if let zip = scan.zip {
                ShareLink(item: zip) {
                    Image(systemName: "square.and.arrow.up")
                }
                .buttonStyle(.borderless)
            } else {
                Text("unfinished").font(.caption).foregroundStyle(.orange)
            }
        }
    }
}

/// The scans in Documents/Scans: one folder each, plus its finished zip.
final class ScanStore: ObservableObject {
    struct Scan: Identifiable {
        let id: URL
        let title: String
        let summary: String
        let zip: URL?
    }

    @Published var scans: [Scan] = []

    static var root: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("Scans", isDirectory: true)
    }

    func newScanFolder() -> URL {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let url = Self.root.appendingPathComponent("Scan_" + f.string(from: Date()), isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func reload() {
        let fm = FileManager.default
        try? fm.createDirectory(at: Self.root, withIntermediateDirectories: true)
        let dirs = (try? fm.contentsOfDirectory(at: Self.root, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        var out: [Scan] = []
        for d in dirs where (try? d.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            let zip = Self.root.appendingPathComponent(d.lastPathComponent + ".zip")
            var summary = ""
            if let data = try? Data(contentsOf: d.appendingPathComponent("scan.json")),
               let m = try? JSONDecoder().decode(ScanManifest.self, from: data) {
                summary = "\(m.objectCount) pieces, \(m.meshFaces / 1000)k mesh faces, \(m.frameCount) photos"
            }
            let title = d.lastPathComponent
                .replacingOccurrences(of: "Scan_", with: "")
                .replacingOccurrences(of: "_", with: " ")
            out.append(Scan(id: d, title: title, summary: summary,
                            zip: fm.fileExists(atPath: zip.path) ? zip : nil))
        }
        scans = out.sorted { $0.id.lastPathComponent > $1.id.lastPathComponent }
    }

    func delete(_ scan: Scan) {
        try? FileManager.default.removeItem(at: scan.id)
        if let z = scan.zip { try? FileManager.default.removeItem(at: z) }
        reload()
    }
}
