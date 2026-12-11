"""Decimate a binary STL by vertex clustering and write a GLB (glTF 2.0), stdlib only.
usage: stl2glb.py in.stl out.glb target_triangles [scale=0.001]
STL is taken as Z-up millimetres; the GLB is Y-up metres, centred on the bounding box."""
import json, math, struct, sys, time

src, dst, target = sys.argv[1], sys.argv[2], int(sys.argv[3])
scale = float(sys.argv[4]) if len(sys.argv) > 4 else 0.001
t0 = time.time()
data = open(src, "rb").read()
n = struct.unpack_from("<I", data, 80)[0]
assert 84 + 50 * n == len(data), "not a binary STL"
tris = []
mn = [1e30] * 3; mx = [-1e30] * 3
for rec in struct.iter_unpack("<12fH", memoryview(data)[84:]):
    v = rec[3:12]
    tris.append(v)
    for k in range(3):
        a, b, c = v[k], v[k + 3], v[k + 6]
        lo = a if a < b else b; lo = lo if lo < c else c
        hi = a if a > b else b; hi = hi if hi > c else c
        if lo < mn[k]: mn[k] = lo
        if hi > mx[k]: mx[k] = hi
del data
print(f"read {n} triangles in {time.time()-t0:.1f}s, bbox {mn} .. {mx}", flush=True)
size = [mx[k] - mn[k] for k in range(3)]
centre = [(mx[k] + mn[k]) / 2 for k in range(3)]


def cluster(cell):
    inv = 1.0 / cell
    ids = {}
    out = set()
    for v in tris:
        c = []
        for j in (0, 3, 6):
            key = (int((v[j] - mn[0]) * inv), int((v[j + 1] - mn[1]) * inv), int((v[j + 2] - mn[2]) * inv))
            i = ids.get(key)
            if i is None:
                i = ids[key] = len(ids)
            c.append(i)
        a, b, cc = c
        if a != b and b != cc and a != cc:
            # keep winding, dedupe by rotation
            r = min((a, b, cc), (b, cc, a), (cc, a, b))
            out.add(r)
    return ids, out


# search the cell size for about `target` triangles (count scales ~ 1/cell^2)
cell = max(size) / math.sqrt(target) * 0.6
for it in range(6):
    ids, faces = cluster(cell)
    print(f"cell {cell:.3f} -> {len(faces)} triangles, {len(ids)} vertices", flush=True)
    if 0.8 * target <= len(faces) <= 1.25 * target:
        break
    cell *= math.sqrt(len(faces) / target)

# representative vertex: mean of the original vertices in the cell
inv = 1.0 / cell
acc = [[0.0, 0.0, 0.0, 0] for _ in range(len(ids))]
for v in tris:
    for j in (0, 3, 6):
        key = (int((v[j] - mn[0]) * inv), int((v[j + 1] - mn[1]) * inv), int((v[j + 2] - mn[2]) * inv))
        a = acc[ids[key]]
        a[0] += v[j]; a[1] += v[j + 1]; a[2] += v[j + 2]; a[3] += 1
del tris
used = sorted({i for f in faces for i in f})
remap = {o: k for k, o in enumerate(used)}
pos = []
for o in used:
    a = acc[o]
    x, y, z = a[0] / a[3] - centre[0], a[1] / a[3] - centre[1], a[2] / a[3] - centre[2]
    pos.append((x * scale, z * scale, -y * scale))  # Z-up -> Y-up
faces = [(remap[a], remap[b], remap[c]) for a, b, c in faces]
# smooth normals (area weighted)
nrm = [[0.0, 0.0, 0.0] for _ in pos]
for a, b, c in faces:
    pa, pb, pc = pos[a], pos[b], pos[c]
    ux, uy, uz = pb[0] - pa[0], pb[1] - pa[1], pb[2] - pa[2]
    vx, vy, vz = pc[0] - pa[0], pc[1] - pa[1], pc[2] - pa[2]
    nx, ny, nz = uy * vz - uz * vy, uz * vx - ux * vz, ux * vy - uy * vx
    for i in (a, b, c):
        m = nrm[i]; m[0] += nx; m[1] += ny; m[2] += nz
for m in nrm:
    l = math.sqrt(m[0] ** 2 + m[1] ** 2 + m[2] ** 2) or 1.0
    m[0] /= l; m[1] /= l; m[2] /= l
pb = b"".join(struct.pack("<3f", *p) for p in pos)
nb = b"".join(struct.pack("<3f", *m) for m in nrm)
ib = b"".join(struct.pack("<3I", *f) for f in faces)
blob = pb + nb + ib
pmin = [min(p[k] for p in pos) for k in range(3)]
pmax = [max(p[k] for p in pos) for k in range(3)]
gltf = {
    "asset": {"version": "2.0", "generator": "fpv-sim stl2glb (vertex clustering)",
              "copyright": "CC0 1.0 - 'DJI Controller 3' by Max_206949, printables.com/model/1703221"},
    "scene": 0, "scenes": [{"nodes": [0]}],
    "nodes": [{"mesh": 0, "name": "dji_rc3"}],
    "materials": [{"name": "rc3_plastic", "pbrMetallicRoughness": {"baseColorFactor": [0.18, 0.18, 0.19, 1], "metallicFactor": 0.0, "roughnessFactor": 0.6}}],
    "meshes": [{"name": "dji_rc3", "primitives": [{"attributes": {"POSITION": 0, "NORMAL": 1}, "indices": 2, "material": 0}]}],
    "buffers": [{"byteLength": len(blob)}],
    "bufferViews": [
        {"buffer": 0, "byteOffset": 0, "byteLength": len(pb), "target": 34962},
        {"buffer": 0, "byteOffset": len(pb), "byteLength": len(nb), "target": 34962},
        {"buffer": 0, "byteOffset": len(pb) + len(nb), "byteLength": len(ib), "target": 34963},
    ],
    "accessors": [
        {"bufferView": 0, "componentType": 5126, "count": len(pos), "type": "VEC3", "min": pmin, "max": pmax},
        {"bufferView": 1, "componentType": 5126, "count": len(nrm), "type": "VEC3"},
        {"bufferView": 2, "componentType": 5125, "count": 3 * len(faces), "type": "SCALAR"},
    ],
}
js = json.dumps(gltf, separators=(",", ":")).encode()
js += b" " * (-len(js) % 4)
blob += b"\0" * (-len(blob) % 4)
out = struct.pack("<3I", 0x46546C67, 2, 12 + 8 + len(js) + 8 + len(blob))
out += struct.pack("<2I", len(js), 0x4E4F534A) + js + struct.pack("<2I", len(blob), 0x004E4942) + blob
open(dst, "wb").write(out)
print(f"wrote {dst}: {len(faces)} triangles, {len(pos)} vertices, {len(out)/1e6:.1f} MB, size {[round(pmax[k]-pmin[k],4) for k in range(3)]} m, {time.time()-t0:.0f}s")
