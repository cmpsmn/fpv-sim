# DJI FPV Remote Controller 3, 3D model

- `dji_rc3.glb`: game-ready mesh. 121,335 triangles, 2.9 MB, glTF 2.0, Y-up, metres, centred on its bounding box. It measures 0.165 × 0.072 × 0.118 m. One mesh with one dark grey material: the sticks, switches and buttons are not separate parts.
- Source: "DJI Controller 3" by **Max_206949** on Printables, https://printables.com/model/1703221-dji-controller-3. The model page PDF is kept here as `printables-1703221-dji-controller-3.pdf`.
- **License: CC0 1.0 (Public Domain)**, https://creativecommons.org/share-your-work/public-domain/cc0/ (as stated on the model page). Attribution isn't required, but it's given here anyway.
- The original `dji-controller-3.stl` (binary STL, 2,529,471 triangles, 126 MB, Z-up millimetres, downloaded by Simon on 2026-12-11) is **not** in the repo: it's over GitHub's 100 MB file limit. To rebuild the GLB from it:
  `python3 tools/meshes/stl2glb.py dji-controller-3.stl game/assets/rc3/dji_rc3.glb 120000`
  (stdlib-only vertex-clustering decimation: a cell size of about 1 mm, smooth area-weighted normals).
