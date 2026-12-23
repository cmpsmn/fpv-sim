# FPV Scan (iPhone companion app)

Scans a real room with the LiDAR camera so the simulator can rebuild it as a map, with
the furniture and the things lying around as close to the real ones as the scan allows.

Needs an iPhone or iPad with LiDAR (Pro models) on iOS 17 or newer, and a Mac with
Xcode 15 or newer to install it.

## Install on your iPhone (free Apple ID)

1. Open `ios/FPVScan.swiftpm` in Xcode (double-click it, or File > Open).
2. Select the "FPV Scan" target, Signing & Capabilities, and pick your Apple ID as the
   team (Xcode > Settings > Accounts adds one). If Xcode says the bundle identifier is
   taken, change `com.campeistudio.fpvscan` to anything unique.
3. Plug in the iPhone, choose it as the run destination and press Run.
4. The first time, on the iPhone: Settings > General > VPN & Device Management, trust
   your developer certificate. Turn on Developer Mode if iOS asks.

With a free Apple ID the app runs for 7 days, then Xcode has to install it again.

## Scanning

1. **Room pass.** Walk the room's walls slowly. RoomPlan finds walls (blue), doors and
   windows (teal) and furniture (orange boxes); the grey wireframe is the LiDAR mesh. The
   plan at the bottom fills in as you go.
2. Tap **Room done, scan details**.
3. **Detail pass.** Go round every table, chair and sofa, close up (30 to 80 cm), and get
   low for legs. Sweep over the things on the floor and on tables. A piece's box turns
   green once it is covered well enough to fit a model to.
4. Tap **Finish scan**. The app colours the mesh from the photos and packs a zip.
5. **Send to Mac** (AirDrop), then in the simulator open the map editor (key E),
   Import…, and pick the zip.

## What the zip holds

| File | What |
| --- | --- |
| `scan.json` | manifest: format `fpvscan` version 1, counts, the class names |
| `room.json` | RoomPlan's `CapturedRoom` (walls, openings, furniture boxes), JSONEncoder |
| `mesh.ply` | the LiDAR mesh, binary little endian: per vertex x y z, nx ny nz (float), red green blue (uchar); per face 3 indices and an ARKit classification (0 none, 1 wall, 2 floor, 3 ceiling, 4 table, 5 seat, 6 window, 7 door) |
| `frames.json` | each photo's camera pose and intrinsics |
| `frames/` | photos (JPEG 960 x 720) and LiDAR depth (Float16 256 x 192), only with "Include photos" |

All of it is in one frame, ARKit's world frame (metres, y up), so the simulator can lay
the mesh over the room without any alignment.
