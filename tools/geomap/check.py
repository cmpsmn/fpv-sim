#!/usr/bin/env python3
"""Scores a built map against the measurements, and against data the build did not use.

    python3 tools/geomap/check.py PLACE.json DATA_DIR MAP.fpvmap BUILD_REPORT.json OUT_DIR

Writes OUT_DIR/check.json and pictures:
  heights.jpg   laser surface | the map's surface | difference (red: map higher, blue: lower)
  overlay.jpg   the map's buildings (outlines), trees (circles) and objects on the aerial photo
Checks:
  terrain     the map's 2 m ground against the full laser terrain model, away from buildings
  roofs       the map's roofs against the laser surface model (inside footprints, 1 m in
              from the walls, and everywhere); the build fitted to this, so it shows fit
              quality, not independent truth
  footprints  OpenStreetMap outlines against the city's surveyed ones (Vienna: independent)
  trees       the canopy tree finder against Vienna's tree register (independent): found,
              missed, false, position error; it is the method the La Valle map relies on
"""
import json
import math
import os
import sys
import zipfile

import numpy as np
import shapely
from PIL import Image, ImageDraw
from pyproj import Transformer
from shapely.geometry import Point, Polygon, shape

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import geo  # noqa: E402


def stats(d, tol=(0.3, 0.5, 1.0)):
    d = d[~np.isnan(d)]
    if len(d) == 0:
        return {}
    out = {"n": int(len(d)), "median_abs_m": round(float(np.median(np.abs(d))), 3),
           "rmse_m": round(float(np.sqrt(np.mean(d ** 2))), 3), "bias_m": round(float(np.median(d)), 3)}
    for t in tol:
        out[f"within_{t}m_pct"] = round(100 * float(np.mean(np.abs(d) <= t)), 1)
    return out


def plane_of(s):
    cs = np.array(s["points"], float)
    hs = np.array(s["tops"], float)
    A = np.column_stack([cs, np.ones(len(cs))])
    coef, *_ = np.linalg.lstsq(A, hs, rcond=None)
    return coef


def main():
    place = geo.load_json(sys.argv[1])
    data, map_path, rep_path, out = sys.argv[2:6]
    os.makedirs(out, exist_ok=True)
    rep = geo.load_json(rep_path)
    d = json.loads(zipfile.ZipFile(map_path).read("map.json"))
    base = rep["base_height_m"]
    fr = geo.Frame(place, base)
    dtm = geo.Raster(os.path.join(data, "dtm.tif"), place["crs"])
    dsm = geo.Raster(os.path.join(data, "dsm.tif"), place["crs"])
    res = 0.5
    h = fr.half
    n = int(2 * h / res)
    xs = -h + (np.arange(n) + 0.5) * res
    XX, ZZ = np.meshgrid(xs, xs)
    E, N = fr.to_world(XX, ZZ)
    check = {"place": place["title"], "estimated": rep["estimated"], "counts": rep["counts"],
             "build_checks": rep["checks"]}

    # Model surface: highest column top over each pixel.
    cols = [s for s in d["shapes"] if s["type"] == "column"]
    polys = [Polygon(s["points"]).buffer(0.01) for s in cols]
    coefs = [plane_of(s) for s in cols]
    model = np.full(XX.shape, np.nan)
    tree = shapely.STRtree(polys)
    P = shapely.points(XX.ravel(), ZZ.ravel())
    pi, gi = tree.query(P, predicate="within")
    flat = model.ravel()
    for p, g in zip(pi, gi):
        c = coefs[g]
        v = c[0] * XX.ravel()[p] + c[1] * ZZ.ravel()[p] + c[2]
        if np.isnan(flat[p]) or v > flat[p]:
            flat[p] = v
    model = flat.reshape(XX.shape)
    # Footprints only (walls, not the small city walls and kiosks: those are 1-2 m high).
    meas = dsm.sample(E, N) - base
    ground = dtm.sample(E, N) - base
    bm = ~np.isnan(model) & (model - ground > 2.5)
    fp = shapely.union_all([p for p, s in zip(polys, cols) if max(s["tops"]) - s["bottom"] > 3.0])
    core = fp.buffer(-1.0)
    inner = shapely.contains_xy(core, XX, YY := ZZ) & bm
    diff = model - meas
    check["roofs_inside_1m_from_walls"] = stats(diff[inner])
    check["roofs_all_building_pixels"] = stats(diff[bm])

    # Terrain: the map's own ground (same triangles as the game) against the laser terrain.
    t = d["terrain"]
    g = np.array(t["heights"]).reshape(t["nz"] + 1, t["nx"] + 1)
    c = t["cell"]
    fx = (XX - t["origin"][0]) / c
    fz = (ZZ - t["origin"][1]) / c
    i = np.clip(np.floor(fx).astype(int), 0, t["nx"] - 1)
    j = np.clip(np.floor(fz).astype(int), 0, t["nz"] - 1)
    u = fx - i
    v = fz - j
    a, b, cc, dd = g[j, i], g[j, i + 1], g[j + 1, i + 1], g[j + 1, i]
    tm = np.where(u >= v, a + u * (b - a) + v * (cc - b), a + v * (dd - a) + u * (cc - dd))
    open_ground = ~shapely.contains_xy(fp.buffer(2.0), XX, ZZ) if not fp.is_empty else np.ones(XX.shape, bool)
    check["terrain_open_ground"] = stats((tm - ground)[open_ground], tol=(0.1, 0.25, 0.5))
    check["terrain_relief_m"] = round(float(np.nanmax(ground) - np.nanmin(ground)), 1)

    # Footprints: OpenStreetMap against the city's survey (Vienna).
    tr = Transformer.from_crs(4326, place["crs"], always_xy=True)
    nodes, ways, rels = geo.osm_geoms(geo.load_json(os.path.join(data, "osm.json")))
    osm_polys = []
    for tags, pts, closed, _ in ways:
        if "building" in tags and closed and len(pts) >= 4:
            e, nn = tr.transform(*zip(*pts))
            p = Polygon(zip(e, nn))
            if p.is_valid:
                osm_polys.append(p)
    sq = fr.square()
    osm_u = shapely.union_all(osm_polys).intersection(sq) if osm_polys else Polygon()
    city = os.path.join(data, "wien", "FMZKBKMOGD.json")
    if os.path.exists(city):
        cu = shapely.union_all([shape(f["geometry"]) for f in geo.load_json(city)["features"]
                                if f["properties"].get("LAYER") == "Gebäude"]).intersection(sq)
        best = None
        for de in np.arange(-2, 2.01, 0.25):
            for dn in np.arange(-2, 2.01, 0.25):
                m = shapely.affinity.translate(osm_u, de, dn)
                iou = m.intersection(cu).area / m.union(cu).area
                if best is None or iou > best[0]:
                    best = (iou, de, dn)
        iou0 = osm_u.intersection(cu).area / osm_u.union(cu).area
        # Outline distance: how far OSM's walls are from the surveyed ones (sampled every 0.5 m).
        bd = shapely.segmentize(osm_u.boundary, 0.5)
        pts = shapely.get_coordinates(bd)
        dist = shapely.distance(shapely.points(pts), cu.boundary)
        check["osm_vs_city_footprints"] = {
            "iou": round(iou0, 3), "best_shift_east_north_m": [best[1], best[2]], "iou_after_shift": round(best[0], 3),
            "wall_offset_median_m": round(float(np.median(dist)), 2),
            "wall_offset_p90_m": round(float(np.percentile(dist, 90)), 2)}

    # Trees: canopy finder against the register (Vienna).
    reg_path = os.path.join(data, "wien", "BAUMKATOGD.json")
    det = rep.get("detected_trees", [])
    if os.path.exists(reg_path):
        reg = [(f["geometry"]["coordinates"][0], f["geometry"]["coordinates"][1], f["properties"])
               for f in geo.load_json(reg_path)["features"]]
        # Inside the public park the register lists every tree: score there.
        parks = []
        for tags, pts, closed, _ in ways:
            if closed and tags.get("leisure") == "park" and len(pts) >= 4:
                e, nn = tr.transform(*zip(*pts))
                parks.append(Polygon(zip(e, nn)))
        area = shapely.union_all(parks).intersection(sq) if parks else sq
        reg = [r for r in reg if area.contains(Point(r[0], r[1]))]
        detp = [(t["e"], t["n"], t["h"]) for t in det if area.contains(Point(t["e"], t["n"]))]
        used = set()
        offs = []
        hd = []
        for e, nn, p in sorted(reg, key=lambda r: -(r[2].get("BAUMHOEHE") or 0)):
            best = None
            for k, (e2, n2, h2) in enumerate(detp):
                if k in used:
                    continue
                dd_ = math.hypot(e2 - e, n2 - nn)
                if dd_ <= 4.0 and (best is None or dd_ < best[0]):
                    best = (dd_, k, h2)
            if best:
                used.add(best[1])
                offs.append(best[0])
                cls = p.get("BAUMHOEHE")
                if cls:
                    lo, hi = (cls - 1) * 5, cls * 5
                    hd.append(0.0 if lo <= best[2] <= hi + 1 else min(abs(best[2] - lo), abs(best[2] - hi)))
        small = sum(1 for _, _, p in reg if (p.get("BAUMHOEHE") or 0) <= 1)
        big_found = 0
        used2 = set()
        for e, nn, p in reg:
            if (p.get("BAUMHOEHE") or 0) <= 1:
                continue
            for k, (e2, n2, h2) in enumerate(detp):
                if k not in used2 and math.hypot(e2 - e, n2 - nn) <= 4.0:
                    used2.add(k)
                    big_found += 1
                    break
        check["tree_finder_vs_register"] = {
            "scored_in": "public park (register complete there)" if parks else "whole map",
            "register_trees": len(reg), "register_trees_under_5m": small, "found_within_4m": len(offs),
            "recall_trees_over_5m_pct": round(100 * big_found / max(1, len(reg) - small), 1),
            "recall_pct": round(100 * len(offs) / max(1, len(reg)), 1),
            "false_finds": len(detp) - len(used), "finds": len(detp),
            "precision_pct": round(100 * len(used) / max(1, len(detp)), 1),
            "position_error_median_m": round(float(np.median(offs)), 2) if offs else None,
            "position_error_p90_m": round(float(np.percentile(offs, 90)), 2) if offs else None,
            "height_in_register_class_pct": round(100 * float(np.mean(np.array(hd) == 0)), 1) if hd else None}

    # Pictures.
    def grey(arr, lo, hi):
        tt = np.nan_to_num(np.clip((arr - lo) / (hi - lo), 0, 1))
        return (np.stack([tt, tt, tt], -1) * 255).astype(np.uint8)
    lo, hi = np.nanpercentile(meas, 1), np.nanpercentile(meas, 99.7)
    surf = np.where(bm, model, tm)
    dd2 = np.clip(diff / 1.5, -1, 1)
    D = np.full(XX.shape + (3,), 45, np.uint8)
    D[..., 0] = np.where(bm, np.clip(140 + 115 * dd2, 0, 255), 45)
    D[..., 1] = np.where(bm, np.clip(140 - 110 * np.abs(dd2), 0, 255), 45)
    D[..., 2] = np.where(bm, np.clip(140 - 115 * dd2, 0, 255), 45)
    img = np.concatenate([grey(meas, lo, hi), np.full((n, 6, 3), 255, np.uint8), grey(surf, lo, hi),
                          np.full((n, 6, 3), 255, np.uint8), D], 1)
    Image.fromarray(img).save(os.path.join(out, "heights.jpg"), quality=88)

    photo = Image.open(os.path.join(data, "ortho.jpg")).convert("RGB").resize((1600, 1600), Image.LANCZOS)
    dr = ImageDraw.Draw(photo)
    s = 1600 / (2 * h)
    tp = lambda x, z: ((x + h) * s, (z + h) * s)
    for sh in cols:
        if max(sh["tops"]) - sh["bottom"] > 3.0:
            dr.polygon([tp(*p) for p in sh["points"]], outline=(255, 235, 60))
        else:
            dr.polygon([tp(*p) for p in sh["points"]], outline=(255, 120, 255))
    for sh in d["shapes"]:
        if sh["type"] == "sphere" and sh["material"] in ("foliage", "foliage_light"):
            x, _, z = sh["pos"]
            r = sh["radius"] * s
            cx, cz = tp(x, z)
            dr.ellipse([cx - r, cz - r, cx + r, cz + r], outline=(60, 255, 90))
        elif sh["type"] in ("cylinder", "box") and sh["material"] != "bark":
            x, _, z = sh["pos"]
            cx, cz = tp(x, z)
            dr.rectangle([cx - 3, cz - 3, cx + 3, cz + 3], outline=(0, 220, 255))
    for it in d["items"]:
        x, _, z = it["pos"]
        cx, cz = tp(x, z)
        dr.rectangle([cx - 4, cz - 4, cx + 4, cz + 4], fill=(0, 220, 255))
    if os.path.exists(reg_path):
        for e, nn, p in reg:
            x, z = fr.to_local(e, nn)
            cx, cz = tp(float(x), float(z))
            dr.line([cx - 5, cz, cx + 5, cz], fill=(255, 40, 40), width=2)
            dr.line([cx, cz - 5, cx, cz + 5], fill=(255, 40, 40), width=2)
    photo.save(os.path.join(out, "overlay.jpg"), quality=88)
    with open(os.path.join(out, "check.json"), "w") as f:
        json.dump(check, f, indent=1)
    print(json.dumps({k: v for k, v in check.items() if k not in ("estimated", "counts")}, indent=1))


if __name__ == "__main__":
    import shapely.affinity  # noqa: F401
    main()
