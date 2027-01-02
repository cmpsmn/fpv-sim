#!/usr/bin/env python3
"""Builds a flyable .fpvmap of a real place from the data fetch.py downloaded.

    python3 tools/geomap/build.py PLACE.json DATA_DIR OUT.fpvmap [--report REPORT.json]

Method (the open-data pipeline of 3DBAG and Vienna's LOD2.1 roof model, simplified):
  terrain    laser terrain model (DTM) averaged onto a 2 m height grid, aerial photo on top
  buildings  surveyed footprints (Vienna's Flächen-Mehrzweckkarte, or OpenStreetMap), cut
             into convex pieces; the roof is fitted to the laser surface model (DSM) inside
             each footprint as the best of flat, shed, gable and hip planes, or, when none
             fits, a small roof height grid (TIN) taken from the DSM
  trees      Vienna's tree register (position, trunk, species) with height and crown
             measured in the canopy height model (DSM - DTM); elsewhere trees are found in
             the canopy model (local maxima + watershed crowns)
  objects    benches, lamps, bollards, bins, fences, walls from OpenStreetMap and, in
             Vienna, the city's walls and small structures
Everything the data does not measure (a bench's facing, a lamp's height, a crown's lowest
branches) is estimated and listed as such in the report.
"""
import io
import json
import math
import os
import sys
import zipfile

import numpy as np
import shapely
import shapely.ops
import shapely.affinity
from PIL import Image
from pyproj import Transformer
from scipy import ndimage
from shapely.geometry import LineString, Point, Polygon, shape
from skimage.segmentation import watershed

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import geo  # noqa: E402

REPORT = {"estimated": [], "counts": {}, "checks": {}}


def note(what):
    if what not in REPORT["estimated"]:
        REPORT["estimated"].append(what)


# ---------------------------------------------------------------- terrain

def terrain(place, fr, dtm):
    cell = place.get("cell", 2.0)
    n = int(round(place["size"] / cell))
    x0 = -fr.half
    z0 = -fr.half
    # Each corner: the mean of the laser terrain over the cell round it (9 samples).
    off = np.array([-1, 0, 1]) * cell / 3
    hs = np.zeros((n + 1, n + 1))
    xs = x0 + np.arange(n + 1) * cell
    zs = z0 + np.arange(n + 1) * cell
    XX, ZZ = np.meshgrid(xs, zs)
    acc = np.zeros_like(XX)
    for dx in off:
        for dz in off:
            e, nn = fr.to_world(XX + dx, ZZ + dz)
            acc += dtm.sample(e, nn)
    hs = acc / 9.0
    if np.isnan(hs).any():
        hs = np.where(np.isnan(hs), np.nanmin(hs), hs)
    return {"origin": [x0, z0], "cell": cell, "nx": n, "nz": n, "grid": hs}


def terrain_height(ter, x, z):
    """Bilinear height on the map's own terrain (what the drone meets), local metres."""
    c = ter["cell"]
    g = ter["grid"]
    fx = (np.asarray(x) - ter["origin"][0]) / c
    fz = (np.asarray(z) - ter["origin"][1]) / c
    i = np.clip(np.floor(fx).astype(int), 0, ter["nx"] - 1)
    j = np.clip(np.floor(fz).astype(int), 0, ter["nz"] - 1)
    u = np.clip(fx - i, 0, 1)
    v = np.clip(fz - j, 0, 1)
    # The same two triangles per cell as the game (diagonal from (i, j) to (i+1, j+1)).
    a, b, cc, d = g[j, i], g[j, i + 1], g[j + 1, i + 1], g[j + 1, i]
    upper = u >= v
    return np.where(upper, a + u * (b - a) + v * (cc - b), a + v * (d - a) + u * (cc - d))


# ---------------------------------------------------------------- roofs

def _planes_eval(planes, P):
    """Roof = lowest of the planes (a + b*x + c*y) at each point."""
    return np.min(np.stack([a + b * P[:, 0] + c * P[:, 1] for a, b, c in planes]), axis=0)


def fit_roof(poly, dsm, dtm_floor):
    """Best roof for a footprint (place CRS), as planes h = a + b*e + c*n (lowest wins).
    Returns (planes, rmse, kind, n_samples)."""
    inner = poly.buffer(-0.5)
    if inner.is_empty or inner.area < 4:
        inner = poly
    pts = geo.grid_in(inner, min(0.5, dsm.res))
    if len(pts) < 6:
        c = poly.representative_point()
        pts = np.array([[c.x, c.y]])
    h = dsm.sample(pts[:, 0], pts[:, 1])
    ok = ~np.isnan(h)
    pts, h = pts[ok], h[ok]
    if len(h) < 3:
        return [(dtm_floor + 3.0, 0.0, 0.0)], 9.9, "guess", 0
    u, v, ctr, L, W = geo.min_rect_axes(poly)
    Q = pts - ctr
    pu = Q @ u
    pv = Q @ v

    def to_world_plane(a, bu, bv):
        # h = a + bu*pu + bv*pv with pu = (p - ctr).u  ->  a' + b*e + c*n
        b = bu * u[0] + bv * v[0]
        c = bu * u[1] + bv * v[1]
        return (a - b * ctr[0] - c * ctr[1], b, c)

    cands = []

    def robust(fun):
        keep = np.ones(len(h), bool)
        best = None
        for _ in range(3):
            if keep.sum() < 3:
                break
            planes = fun(keep)
            if planes is None:
                return None
            r = h - _planes_eval(planes, pts)
            rmse = float(np.sqrt(np.mean(r[keep] ** 2)))
            best = (planes, rmse, int(keep.sum()))
            # Chimneys, dormers, overhanging trees, wall pixels: leave out big misses.
            keep = np.abs(r) < max(0.6, 2.5 * rmse)
        return best

    def lsq(A, y):
        sol, *_ = np.linalg.lstsq(A, y, rcond=None)
        return sol

    # Flat.
    cands.append(("flat", robust(lambda k: [(float(np.median(h[k])), 0.0, 0.0)]), 1))
    # One plane (shed, or a tilted flat roof).
    cands.append(("shed", robust(lambda k: [to_world_plane(*lsq(np.column_stack(
        [np.ones(k.sum()), pu[k], pv[k]]), h[k]))]), 3))

    # Gables with the ridge along u (or along v), ridge line searched.
    for kind, s_ax, t_ax, half in (("gable", pv, pu, W / 2), ("gable_across", pu, pv, L / 2)):
        best = None
        for r0 in np.linspace(-half * 0.4, half * 0.4, 9):
            def fun(k, r0=r0, s_ax=s_ax):
                d = np.abs(s_ax[k] - r0)
                a, s = lsq(np.column_stack([np.ones(k.sum()), -d]), h[k])
                if s <= 0.02:
                    return None
                if kind == "gable":
                    return [to_world_plane(a + s * r0, 0.0, -s), to_world_plane(a - s * r0, 0.0, s)]
                return [to_world_plane(a + s * r0, -s, 0.0), to_world_plane(a - s * r0, s, 0.0)]
            res = robust(fun)
            if res and (best is None or res[1] < best[1]):
                best = res
        cands.append((kind, best, 3))
    # Hip: gable along u with sloped ends (same pitch), ridge half length searched.
    best = None
    for r0 in np.linspace(-W * 0.15, W * 0.15, 5):
        for frac in (0.25, 0.5, 0.75, 1.0, 1.25):
            lh = max(0.0, (L - W) / 2) * frac  # ridge half length (1.0: a regular hip)
            def fun(k, r0=r0, lh=lh):
                d = np.maximum(np.abs(pv[k] - r0), np.abs(pu[k]) - lh)
                a, s = lsq(np.column_stack([np.ones(k.sum()), -d]), h[k])
                if s <= 0.05:
                    return None
                return [to_world_plane(a + s * r0, 0.0, -s), to_world_plane(a - s * r0, 0.0, s),
                        to_world_plane(a - s * lh, -s, 0.0), to_world_plane(a - s * lh, s, 0.0)]
            res = robust(fun)
            if res and (best is None or res[1] < best[1]):
                best = res
    cands.append(("hip", best, 4))
    n = len(h)
    scored = []
    for kind, res, k in cands:
        if res is None:
            continue
        planes, rmse, nn = res
        # Simpler roofs win unless a complex one fits clearly better (BIC-like).
        score = n * math.log(rmse ** 2 + 1e-4) + 6.0 * k * math.log(max(n, 2))
        scored.append((score, kind, planes, rmse))
    scored.sort(key=lambda s: s[0])
    _, kind, planes, rmse = scored[0]
    return planes, rmse, kind, n


def clip_to_planes(piece, planes):
    """Cuts a convex piece into the parts where each plane is the lowest: each part gets a
    flat (possibly sloping) top. Returns [(corners, plane)]."""
    out = []
    P = Polygon(piece)
    big = 1e4
    for i, (a, b, c) in enumerate(planes):
        region = P
        for j, (a2, b2, c2) in enumerate(planes):
            if i == j:
                continue
            # plane_i <= plane_j  <=>  (a - a2) + (b - b2) e + (c - c2) n <= 0
            A, B, C = a - a2, b - b2, c - c2
            nrm = math.hypot(B, C)
            if nrm < 1e-9:
                if A > 0:
                    region = Polygon()
                continue
            # Half plane as a big polygon: points with A + B e + C n <= 0.
            ux, uy = B / nrm, C / nrm          # direction of increase
            q = P.centroid  # the line's point nearest the piece (coordinates are large)
            k = (A + B * q.x + C * q.y) / (nrm * nrm)
            px, py = q.x - k * B, q.y - k * C
            tx, ty = -uy, ux
            hp = Polygon([(px + tx * big, py + ty * big), (px - tx * big, py - ty * big),
                          (px - tx * big - ux * big, py - ty * big - uy * big),
                          (px + tx * big - ux * big, py + ty * big - uy * big)])
            region = region.intersection(hp)
            if region.is_empty:
                break
        for g in geo.polygons(region):
            if g.area > 0.02:
                g = shapely.geometry.polygon.orient(g.simplify(0.01), 1.0)
                cs = [tuple(p) for p in list(g.exterior.coords)[:-1]]
                if 3 <= len(cs) <= 16:
                    out.append((cs, (a, b, c)))
                else:
                    for pc in geo.convex_pieces(g):
                        out.append((pc, (a, b, c)))
    return out


def tin_roof(poly, dsm, step=2.0):
    """Fallback for roofs no plane model fits: small triangles, each corner's height read
    from the smoothed surface model just inside the footprint."""
    inner = poly.buffer(-0.4)
    if inner.is_empty:
        inner = poly
    pts = list(geo.grid_in(poly.buffer(-0.3), step))
    dens = shapely.segmentize(poly.exterior, step)
    pts += [tuple(c) for c in list(dens.coords)[:-1]]
    for ring in poly.interiors:
        pts += [tuple(c) for c in list(shapely.segmentize(ring, step).coords)[:-1]]
    mp = shapely.MultiPoint([tuple(p) for p in pts])
    tris = shapely.delaunay_triangles(mp).geoms
    out = []
    for t in tris:
        if not poly.buffer(0.05).contains(t.centroid) or t.area < 0.02:
            continue
        t = shapely.geometry.polygon.orient(t, 1.0)
        cs = [tuple(c) for c in list(t.exterior.coords)[:-1]]
        hs = []
        for c in cs:
            # Pull edge corners inside so walls don't read the ground below the eaves.
            p = Point(c)
            q = shapely.ops.nearest_points(inner, p)[0] if not inner.contains(p) else p
            ring = [(q.x + dx, q.y + dy) for dx in (-0.5, 0, 0.5) for dy in (-0.5, 0, 0.5)]
            ring = [r for r in ring if poly.contains(Point(r))] or [(q.x, q.y)]
            vals = dsm.sample([r[0] for r in ring], [r[1] for r in ring])
            hs.append(float(np.nanmedian(vals)))
        out.append((cs, hs))
    return out


FACADES = ["facade_cream", "facade_grey", "facade_ochre", "facade_rose", "facade_cream"]


def building(poly, fr, ter, dsm, dtm, style, rng, parts_out, stats, bottom_abs=None, fixed_top=None,
             material=None, roof=None):
    """Adds one building (footprint in place CRS) as columns. Returns its fit record."""
    ring = np.array(poly.exterior.coords)
    ground = float(np.nanmin(dtm.sample(ring[:, 0], ring[:, 1])))
    bottom = (bottom_abs if bottom_abs is not None else ground - 0.5)
    if fixed_top is not None:
        planes, rmse, kind, n = [(fixed_top, 0.0, 0.0)], 0.0, "given", 0
    else:
        planes, rmse, kind, n = fit_roof(poly, dsm, ground)
    rec = {"kind": kind, "rmse": round(rmse, 3), "area": round(poly.area, 1), "ground": round(ground, 2)}
    facade = material or FACADES[rng.integers(len(FACADES))]
    roof_mat = roof or ("roof_tile" if kind in ("gable", "gable_across", "hip", "shed") else "roof_grey")
    tin = kind not in ("given",) and rmse > 0.45 and poly.area > 25
    cols = []
    if tin:
        rec["kind"] = "tin"
        for cs, hs in tin_roof(poly, dsm):
            cols.append((cs, hs))
        # RMSE of the TIN against the surface model, for the report.
        pts = geo.grid_in(poly.buffer(-0.5) if not poly.buffer(-0.5).is_empty else poly, 0.5)
        if len(pts):
            tri_polys = [Polygon(cs) for cs, _ in cols]
            tree = shapely.STRtree(tri_polys)
            res = []
            meas = dsm.sample(pts[:, 0], pts[:, 1])
            for p, m in zip(pts, meas):
                idx = tree.query(Point(p), predicate="intersects")
                if len(idx) == 0 or np.isnan(m):
                    continue
                cs, hs = cols[idx[0]]
                A = np.column_stack([np.array(cs), np.ones(3)])
                w = np.linalg.lstsq(A.T, np.array([p[0], p[1], 1.0]), rcond=None)[0]
                res.append(float(np.dot(w, hs)) - m)
            if res:
                r = np.array(res)
                r = r[np.abs(r) < 3]
                rec["rmse"] = round(float(np.sqrt(np.mean(r ** 2))), 3) if len(r) else rec["rmse"]
    else:
        for piece in geo.convex_pieces(poly):
            for cs, (a, b, c) in clip_to_planes(piece, planes):
                cols.append((cs, [a + b * x + c * y for x, y in cs]))
    for cs, hs in cols:
        x, z = fr.to_local([c[0] for c in cs], [c[1] for c in cs])
        pts = [[round(float(xx), 3), round(float(zz), 3)] for xx, zz in zip(x, z)]
        # Local z points south, so the plan winding flips: the game takes either.
        tops = [round(max(float(h), bottom + 0.3) - fr.base, 3) for h in hs]
        parts_out.append({"type": "column", "points": pts, "bottom": round(bottom - fr.base, 3), "tops": tops,
                          "material": facade, "top_material": roof_mat})
    rec["columns"] = len(cols)
    rec["top"] = round(float(max(max(h) for _, h in cols)) if cols else 0.0, 2)
    rec["eave"] = round(float(min(min(h) for _, h in cols)) if cols else 0.0, 2)
    stats.append(rec)
    return rec


# ---------------------------------------------------------------- trees

def canopy(place, fr, dsm, dtm, blocked, res=0.5):
    """Canopy height model on a grid over the map square (+ margin), buildings masked."""
    h = fr.half + 10
    n = int(2 * h / res)
    xs = fr.cx - h + (np.arange(n) + 0.5) * res
    ys = fr.cy + h - (np.arange(n) + 0.5) * res
    XX, YY = np.meshgrid(xs, ys)
    chm = dsm.sample(XX, YY) - dtm.sample(XX, YY)
    chm = np.nan_to_num(chm, nan=0.0)
    if blocked is not None and not blocked.is_empty:
        m = shapely.contains_xy(blocked, XX, YY)
        chm[m] = 0.0
    chm[chm < 0] = 0
    return chm, XX, YY, res


def detect_trees(chm, XX, YY, res, min_h=2.5):
    """Tree tops = local maxima of the smoothed canopy model in a window that grows with
    height (Popescu & Wynne 2004: crown width ~ 2.5 m + 0.009 h^2); crowns by watershed."""
    sm = ndimage.gaussian_filter(chm, 1.0 / res * 0.5)
    tops = []
    for hb in np.arange(min_h, 45, 2.0):
        ws = 2.51503 + 0.00901 * (hb + 1) ** 2
        rad = max(1, int(round(ws / 2 / res)))
        fp = np.hypot(*np.mgrid[-rad:rad + 1, -rad:rad + 1]) <= rad
        mx = ndimage.maximum_filter(sm, footprint=fp)
        sel = (sm == mx) & (sm >= hb) & (sm < hb + 2.0)
        tops += list(zip(*np.nonzero(sel)))
    markers = np.zeros(chm.shape, int)
    for k, (r, c) in enumerate(tops, 1):
        markers[r, c] = k
    mask = sm > min_h * 0.6
    lab = watershed(-sm, markers, mask=mask)
    out = []
    for k, (r, c) in enumerate(tops, 1):
        area = float((lab == k).sum()) * res * res
        out.append({"e": float(XX[r, c]), "n": float(YY[r, c]), "h": float(chm[r, c]),
                    "crown_r": math.sqrt(area / math.pi) if area > 0 else 1.0})
    return out, lab


def tree_shapes(fr, ter, x, z, h, crown_r, trunk_r, out):
    g = float(terrain_height(ter, x, z))
    h = max(2.0, h)
    crown_r = float(np.clip(crown_r, 0.6, 14.0))
    base = max(1.2, min(h * 0.38, h - 1.2 * crown_r)) if h > 4 else h * 0.3
    depth = h - base
    rc = min(crown_r, depth / 2)
    out.append({"type": "cylinder", "pos": [round(x, 3), round(g + base / 2 + 0.2, 3), round(z, 3)], "rot": [0, 0, 0],
                "radius": round(trunk_r, 3), "radius_top": round(trunk_r * 0.7, 3), "height": round(base + 0.6, 3),
                "material": "bark", "solid": True})
    out.append({"type": "sphere", "pos": [round(x, 3), round(g + h - rc, 3), round(z, 3)], "rot": [0, 0, 0],
                "radius": round(rc, 3), "material": "foliage", "solid": True})
    # Wide, low crowns: a ring of clumps fills out to the measured crown radius.
    if crown_r > rc * 1.25:
        rs = min(rc * 0.85, crown_r * 0.55)
        k = 6 if crown_r > 4 else 4
        for i in range(k):
            a = 2 * math.pi * i / k + (x * 7.1 + z * 3.3) % 1.0
            d = crown_r - rs
            out.append({"type": "sphere", "pos": [round(x + d * math.cos(a), 3), round(g + h - rc - rs * 0.3, 3),
                                                  round(z + d * math.sin(a), 3)],
                        "rot": [0, 0, 0], "radius": round(rs, 3),
                        "material": "foliage_light" if i % 2 else "foliage", "solid": True})


# ---------------------------------------------------------------- small things

def line_boxes(fr, ter, pts_local, height, thick, material, out, lift=0.0):
    for (x1, z1), (x2, z2) in zip(pts_local[:-1], pts_local[1:]):
        L = math.hypot(x2 - x1, z2 - z1)
        if L < 0.05:
            continue
        mx, mz = (x1 + x2) / 2, (z1 + z2) / 2
        g = float(np.max(terrain_height(ter, np.array([x1, mx, x2]), np.array([z1, mz, z2]))))
        yaw = math.degrees(math.atan2(-(z2 - z1), x2 - x1))
        out.append({"type": "box", "pos": [round(mx, 3), round(g + lift + height / 2 - 0.1, 3), round(mz, 3)],
                    "rot": [0, round(yaw, 2), 0], "size": [round(L + thick * 0.5, 3), round(height + 0.2, 3), thick],
                    "material": material, "solid": True})


def path_yaw(paths, x, z):
    """Facing of a bench: along the nearest path (OSM has no direction for benches)."""
    best = None
    for ls in paths:
        d = ls.distance(Point(x, z))
        if best is None or d < best[0]:
            best = (d, ls)
    if best is None or best[0] > 8:
        return 0.0, None
    ls = best[1]
    s = ls.project(Point(x, z))
    p1 = ls.interpolate(max(0, s - 0.5))
    p2 = ls.interpolate(min(ls.length, s + 0.5))
    yaw = math.degrees(math.atan2(-(p2.y - p1.y), p2.x - p1.x))
    # Face the path: the bench's back away from it.
    q = ls.interpolate(s)
    side = (p2.x - p1.x) * (z - p1.y) - (p2.y - p1.y) * (x - p1.x)
    return yaw + (180.0 if side > 0 else 0.0), best[0]


# ---------------------------------------------------------------- registration

def footprint_shift(polys, fr, dsm, dtm, reach=3.0, step=0.25):
    """How far the footprints sit off the laser scan: the shift (east, north) that best
    lines them up with the raised ground (surface model 2.5 m over the terrain), searched
    within `reach` metres near the footprints only. Returns (de, dn, iou_before, iou_after)."""
    U = shapely.union_all(polys)
    near = U.buffer(reach + 1).intersection(fr.square(5))
    res = 0.5
    pts = geo.grid_in(near, res)
    if len(pts) < 50:
        return 0.0, 0.0, 0.0, 0.0
    raised = (dsm.sample(pts[:, 0], pts[:, 1]) - dtm.sample(pts[:, 0], pts[:, 1])) > 2.5
    best = None
    iou0 = None
    for de in np.arange(-reach, reach + 1e-6, step):
        for dn in np.arange(-reach, reach + 1e-6, step):
            m = shapely.contains_xy(U, pts[:, 0] - de, pts[:, 1] - dn)
            iou = (m & raised).sum() / max(1, (m | raised).sum())
            if abs(de) < 1e-9 and abs(dn) < 1e-9:
                iou0 = iou
            if best is None or iou > best[0] + 1e-9 or (abs(iou - best[0]) < 1e-9 and math.hypot(de, dn) < math.hypot(best[1], best[2])):
                best = (iou, de, dn)
    return float(best[1]), float(best[2]), float(iou0), float(best[0])


# ---------------------------------------------------------------- main

def main():
    args = sys.argv[1:]
    place = geo.load_json(args[0])
    data = args[1]
    out_path = args[2]
    report_path = args[args.index("--report") + 1] if "--report" in args else None
    rng = np.random.default_rng(7)
    dtm = geo.Raster(os.path.join(data, "dtm.tif"), place["crs"])
    dsm = geo.Raster(os.path.join(data, "dsm.tif"), place["crs"])
    fr = geo.Frame(place)
    sq = fr.square()
    ter = terrain(place, fr, dtm)
    fr.base = math.floor(float(np.min(ter["grid"])))
    ter["grid"] = ter["grid"] - fr.base
    REPORT["base_height_m"] = fr.base
    tr = Transformer.from_crs(4326, place["crs"], always_xy=True)
    osm = geo.load_json(os.path.join(data, "osm.json"))
    nodes, ways, rels = geo.osm_geoms(osm)

    shift = [0.0, 0.0]

    def proj(pts):
        e, n = tr.transform([p[0] for p in pts], [p[1] for p in pts])
        return [(a + shift[0], b + shift[1]) for a, b in zip(e, n)]

    shapes = []
    items = []
    bstats = []
    footprints = []  # place CRS polygons of the buildings used (for the canopy mask)
    osm_buildings = []
    for tags, pts, closed, wid in ways:
        if "building" in tags and closed and len(pts) >= 4:
            p = Polygon(proj(pts))
            if p.is_valid and p.area > 2:
                osm_buildings.append((p, tags))
    for tags, outer, inner in rels:
        if "building" in tags and outer:
            try:
                p = Polygon(proj(outer[0]), [proj(r) for r in inner])
                if p.is_valid:
                    osm_buildings.append((p, tags))
            except Exception:
                pass
    REPORT["osm_buildings"] = len(osm_buildings)
    # OpenStreetMap is traced by hand over older photos: line it up with the laser scan
    # (one shift for all of it), and say how far off it was.
    inside = [p for p, _ in osm_buildings if sq.intersects(p)]
    if inside:
        de, dn, i0, i1 = footprint_shift(inside, fr, dsm, dtm)
        REPORT["checks"]["osm_shift_m"] = {"east": de, "north": dn, "iou_before": round(i0, 3), "iou_after": round(i1, 3)}
        # Only when it clearly lines up better (a flat IoU means the shift is noise).
        if place.get("register_osm", True) and math.hypot(de, dn) >= 0.25 and i1 >= i0 + 0.02:
            shift[0], shift[1] = de, dn
            osm_buildings = [(shapely.affinity.translate(p, de, dn), t) for p, t in osm_buildings]

    if place["buildings"] == "osm":
        moved = []
        for p, tags in osm_buildings:
            if not sq.intersects(p.centroid.buffer(1)):
                continue
            # Each outline traced a little differently: a last nudge (under 2 m) per building.
            de, dn, i0, i1 = footprint_shift([p], fr, dsm, dtm, reach=2.0)
            if i1 > i0 + 0.02 and max(abs(de), abs(dn)) < 2.0:  # at the search edge: not trusted
                p = shapely.affinity.translate(p, de, dn)
                moved.append(round(math.hypot(de, dn), 2))
            p = p.intersection(fr.square(15))
            for part in geo.polygons(p):
                building(part, fr, ter, dsm, dtm, "osm", rng, shapes, bstats)
                footprints.append(part)
        REPORT["checks"]["osm_building_nudges_m"] = moved
        note("Walls are straight up from the ground to the roof; balconies, eaves overhangs and "
             "dormers are left out (the footprint is the building's outline from OpenStreetMap)")
    elif place["buildings"] == "wien_bkm":
        bkm = geo.load_json(os.path.join(data, "wien", "FMZKBKMOGD.json"))
        for f in bkm["features"]:
            p = shape(f["geometry"])
            pr = f["properties"]
            if not sq.intersects(p):
                continue
            p = p.intersection(fr.square(10))
            layer = pr.get("LAYER")
            for part in geo.polygons(p):
                if part.area < 0.5:
                    continue
                ring = np.array(part.exterior.coords)
                g = float(np.nanmin(dtm.sample(ring[:, 0], ring[:, 1])))
                if layer in ("Gebäude",):
                    rec = building(part, fr, ter, dsm, dtm, "wien", rng, shapes, bstats)
                    if pr.get("O_KOTE") and pr.get("HOEHE_DGM"):
                        rec["city_height"] = round(pr["O_KOTE"] - pr["HOEHE_DGM"], 2)
                    rec["h_klasse"] = pr.get("H_KLASSE")
                    footprints.append(part)
                elif layer in ("Überbauung", "Flugdach") and pr.get("O_KOTE") and pr.get("U_KOTE"):
                    # Parts over a passage or a canopy: from the city's under and top heights.
                    bot = g + (pr["U_KOTE"] - pr["HOEHE_DGM"])
                    top = g + (pr["O_KOTE"] - pr["HOEHE_DGM"])
                    if layer == "Überbauung":
                        rec = building(part, fr, ter, dsm, dtm, "wien", rng, shapes, bstats, bottom_abs=bot)
                    else:
                        building(part, fr, ter, dsm, dtm, "wien", rng, shapes, [], bottom_abs=bot,
                                 fixed_top=max(top, bot + 0.15), material="metal", roof="glass")
                    footprints.append(part)
                elif layer in ("Telefonzelle", "Stationseinrichtung", "Portal"):
                    hgt = {"Telefonzelle": 2.3, "Stationseinrichtung": 2.6, "Portal": 3.0}[layer]
                    building(part, fr, ter, dsm, dtm, "wien", rng, shapes, [], fixed_top=g + hgt,
                             material="metal", roof="roof_grey")
                    note(f"{layer} height {hgt} m (the city's data has no height for it)")
        note("Building walls are straight up from the ground to the roof; balconies and bay windows are "
             "left out (the city's footprints are the walls' lines)")
    REPORT["counts"]["building_parts"] = len(bstats)
    REPORT["buildings"] = bstats

    blocked = shapely.union_all([f.buffer(1.0) for f in footprints]) if footprints else None

    # Trees.
    chm, XX, YY, res = canopy(place, fr, dsm, dtm, blocked, res=max(0.5, dsm.res))
    det, lab = detect_trees(chm, XX, YY, res)
    REPORT["detected_trees"] = [{"e": round(t["e"], 2), "n": round(t["n"], 2), "h": round(t["h"], 2),
                                 "crown_r": round(t["crown_r"], 2)} for t in det]
    trees = []
    if place["trees"] == "chm":
        for t in det:
            trees.append({**t, "trunk_r": 0.12 + t["h"] * 0.012, "source": "canopy"})
        note("Tree trunks: thickness from the tree's height; lowest branches at about 40 % of the height")
    elif place["trees"] == "wien_register":
        reg = geo.load_json(os.path.join(data, "wien", "BAUMKATOGD.json"))
        REPORT["register_trees"] = []
        for f in reg["features"]:
            e, n = f["geometry"]["coordinates"][:2]
            p = f["properties"]
            # Height and crown: measured in the canopy model round the registered trunk.
            r_cls = {1: 1.5, 2: 2.5, 3: 4.5, 4: 6.5, 5: 8.5, 6: 10.5, 7: 12.5, 8: 14.5}.get(
                p.get("KRONENDURCHMESSER"), 3.0)
            rr = max(2.0, r_cls * 0.8)
            m = np.hypot(XX - e, YY - n) <= rr
            hmax = float(chm[m].max()) if m.any() else 0.0
            h_cls = {1: 3.0, 2: 7.5, 3: 12.5, 4: 17.5, 5: 22.5, 6: 27.5, 7: 32.5, 8: 37.5}.get(p.get("BAUMHOEHE"), 8.0)
            h = hmax if hmax > 1.5 else h_cls
            lid = lab[m]
            lid = lid[lid > 0]
            crown = r_cls
            if len(lid):
                k = np.bincount(lid).argmax()
                area = float((lab == k).sum()) * res * res
                crown_meas = math.sqrt(area / math.pi)
                # A crown shared with neighbours: keep the register's size class.
                crown = crown_meas if 0.5 * r_cls <= crown_meas <= 1.6 * r_cls + 1 else r_cls
            trunk_r = max(0.05, (p.get("STAMMUMFANG") or 60) / 100 / (2 * math.pi))
            trees.append({"e": e, "n": n, "h": h, "crown_r": crown, "trunk_r": trunk_r, "source": "register"})
            REPORT["register_trees"].append({"e": e, "n": n, "h_cls": p.get("BAUMHOEHE_TXT"),
                                             "crown_cls": p.get("KRONENDURCHMESSER_TXT"), "h_laser": round(hmax, 2),
                                             "crown_used": round(crown, 2), "species": p.get("GATTUNG_ART")})
        # Private gardens and courtyards are not in the register: there the canopy finder's
        # trees fill in (not in public parks, where the register is complete).
        parks = [Polygon(proj(pts)) for tags, pts, closed, _ in ways
                 if closed and tags.get("leisure") == "park" and len(pts) >= 4]
        park_u = shapely.union_all(parks) if parks else Polygon()
        regp = [(t["e"], t["n"]) for t in trees]
        added = 0
        for t in det:
            if park_u.contains(Point(t["e"], t["n"])):
                continue
            if any(math.hypot(t["e"] - e, t["n"] - n) < 4.0 for e, n in regp):
                continue
            trees.append({**t, "trunk_r": 0.12 + t["h"] * 0.012, "source": "canopy"})
            added += 1
        REPORT["counts"]["canopy_trees_added"] = added
        note("Trees in courtyards and private gardens (not in the city's register) come from the laser "
             "canopy: position about 1.6 m off, trunk thickness from the height")
        note("Crowns are one to seven spheres sized from the laser canopy (or the register's size class); "
             "the lowest branches are at about 40 % of the tree's height")
    for t in trees:
        x, z = fr.to_local(t["e"], t["n"])
        if abs(x) > fr.half or abs(z) > fr.half:
            continue
        tree_shapes(fr, ter, float(x), float(z), t["h"], t["crown_r"], t["trunk_r"], shapes)
    REPORT["counts"]["trees"] = sum(1 for t in trees if max(abs(v) for v in fr.to_local(t["e"], t["n"])) <= fr.half)

    # Paths (for bench facing) in local coordinates.
    paths = []
    for tags, pts, closed, wid in ways:
        if tags.get("highway") in ("footway", "path", "pedestrian", "cycleway", "service", "residential", "steps",
                                   "living_street", "unclassified", "tertiary", "primary", "secondary"):
            e, n = zip(*proj(pts))
            x, z = fr.to_local(e, n)
            paths.append(LineString(list(zip(x, z))))

    # Point objects from OSM.
    nobj = {}
    for nid, (lon, lat, tags) in nodes.items():
        if not tags:
            continue
        e, n = tr.transform(lon, lat)
        x, z = (float(v) for v in fr.to_local(e + shift[0], n + shift[1]))
        if abs(x) > fr.half or abs(z) > fr.half:
            continue
        g = float(terrain_height(ter, x, z))
        kind = None
        if tags.get("amenity") == "bench" or tags.get("leisure") == "picnic_table":
            yaw, _ = path_yaw(paths, x, z)
            if tags.get("leisure") == "picnic_table":
                shapes.append({"type": "box", "pos": [round(x, 3), round(g + 0.38, 3), round(z, 3)], "rot": [0, yaw, 0],
                               "size": [1.8, 0.76, 1.5], "material": "oak", "solid": True})
                kind = "picnic_table"
            else:
                items.append({"id": "bench", "pos": [round(x, 3), round(g, 3), round(z, 3)], "yaw": round(yaw, 1),
                              "params": {}})
                kind = "bench"
        elif tags.get("highway") == "street_lamp":
            items.append({"id": "street_lamp", "pos": [round(x, 3), round(g, 3), round(z, 3)], "yaw": 0,
                          "params": {"height": 4.5}})
            kind = "street_lamp"
        elif tags.get("barrier") == "bollard":
            shapes.append({"type": "cylinder", "pos": [round(x, 3), round(g + 0.45, 3), round(z, 3)], "rot": [0, 0, 0],
                           "radius": 0.08, "radius_top": 0.08, "height": 0.9, "material": "black", "solid": True})
            kind = "bollard"
        elif tags.get("amenity") == "waste_basket":
            shapes.append({"type": "cylinder", "pos": [round(x, 3), round(g + 0.45, 3), round(z, 3)], "rot": [0, 0, 0],
                           "radius": 0.22, "radius_top": 0.25, "height": 0.9, "material": "shade_metal", "solid": True})
            kind = "waste_basket"
        elif tags.get("emergency") == "fire_hydrant":
            shapes.append({"type": "cylinder", "pos": [round(x, 3), round(g + 0.4, 3), round(z, 3)], "rot": [0, 0, 0],
                           "radius": 0.1, "radius_top": 0.1, "height": 0.8, "material": "paint_red", "solid": True})
            kind = "hydrant"
        elif tags.get("natural") == "shrub":
            items.append({"id": "bush", "pos": [round(x, 3), round(g, 3), round(z, 3)], "yaw": 0,
                          "params": {"radius": 0.7}})
            kind = "shrub"
        elif tags.get("amenity") in ("drinking_water",) or tags.get("man_made") == "water_tap":
            shapes.append({"type": "cylinder", "pos": [round(x, 3), round(g + 0.5, 3), round(z, 3)], "rot": [0, 0, 0],
                           "radius": 0.18, "radius_top": 0.15, "height": 1.0, "material": "metal", "solid": True})
            kind = "drinking_water"
        elif tags.get("amenity") == "post_box":
            shapes.append({"type": "box", "pos": [round(x, 3), round(g + 0.6, 3), round(z, 3)], "rot": [0, 0, 0],
                           "size": [0.45, 1.2, 0.4], "material": "paint_red", "solid": True})
            kind = "post_box"
        elif tags.get("man_made") == "cross":
            shapes.append({"type": "box", "pos": [round(x, 3), round(g + 1.5, 3), round(z, 3)], "rot": [0, 0, 0],
                           "size": [0.2, 3.0, 0.2], "material": "oak", "solid": True})
            kind = "cross"
        if kind:
            nobj[kind] = nobj.get(kind, 0) + 1
    REPORT["counts"]["osm_objects"] = nobj
    note("Benches face along the nearest path (OpenStreetMap has no direction); lamps 4.5 m, bollards "
         "0.9 m, bins 0.9 m (OpenStreetMap has positions only)")

    # Lines: fences, hedges, walls from OSM.
    nline = {}
    for tags, pts, closed, wid in ways:
        b = tags.get("barrier")
        if b not in ("fence", "hedge", "wall", "retaining_wall", "guard_rail", "handrail"):
            continue
        e, n = zip(*proj(pts))
        x, z = fr.to_local(e, n)
        ls = LineString(list(zip(x, z))).intersection(Polygon([(-fr.half, -fr.half), (fr.half, -fr.half),
                                                               (fr.half, fr.half), (-fr.half, fr.half)]))
        for part in getattr(ls, "geoms", [ls]):
            if part.is_empty or part.geom_type != "LineString":
                continue
            c = list(part.coords)
            h = float(tags.get("height", "0").split()[0]) if tags.get("height", "").replace(".", "").isdigit() else None
            if b == "fence":
                line_boxes(fr, ter, c, h or 1.2, 0.05, "metal", shapes)
            elif b == "hedge":
                line_boxes(fr, ter, c, h or 1.4, 0.8, "hedge", shapes)
            elif b in ("guard_rail", "handrail"):
                line_boxes(fr, ter, c, 0.9, 0.08, "metal", shapes)
            else:
                line_boxes(fr, ter, c, h or 1.0, 0.3, "stone", shapes)
            nline[b] = nline.get(b, 0) + 1
    REPORT["counts"]["osm_lines"] = nline
    note("Fences 1.2 m, hedges 1.4 m, walls 1 m high unless OpenStreetMap gives a height")

    # Vienna: the city's own walls (surveyed outlines) and the dog zone's fence.
    if place["buildings"] == "wien_bkm":
        mau = geo.load_json(os.path.join(data, "wien", "FMZKMAUOGD.json"))
        nmau = 0
        for f in mau["features"]:
            p = shape(f["geometry"]).intersection(sq)
            for part in geo.polygons(p):
                if part.area < 0.05:
                    continue
                ring = np.array(part.exterior.coords)
                g = float(np.nanmin(dtm.sample(ring[:, 0], ring[:, 1])))
                top = g + (1.2 if f["properties"].get("LAYER") == "Sockelzaun" else 1.0)
                building(part, fr, ter, dsm, dtm, "wien", rng, shapes, [], fixed_top=top, material="stone",
                         roof="stone")
                nmau += 1
        REPORT["counts"]["city_walls"] = nmau
        note("City walls 1 m, base walls with fence 1.2 m (the city's wall layer has outlines, not heights)")
        hz = geo.load_json(os.path.join(data, "wien", "HUNDEZONEFLOGD.json"))
        for f in hz["features"]:
            ring = shape(f["geometry"]).exterior
            x, z = fr.to_local(*zip(*ring.coords))
            line_boxes(fr, ter, list(zip(x, z)), 1.5, 0.05, "metal", shapes)
        note("Dog zone fence 1.5 m (the city says 1-2 m)")

    # Spawn: an open spot near the middle, 1 m clear above the ground.
    occupied = shapely.union_all([Polygon(s["points"]) for s in shapes if s["type"] == "column"] +
                                 [Point(s["pos"][0], s["pos"][2]).buffer(s.get("radius", 1.0) + 1.0)
                                  for s in shapes if s["type"] in ("sphere", "cylinder")])
    spawn = None
    for rr in np.arange(0, fr.half, 2.0):
        for a in np.linspace(0, 2 * math.pi, 16, endpoint=False):
            x, z = rr * math.cos(a), rr * math.sin(a)
            if not occupied.intersects(Point(x, z).buffer(2.5)):
                spawn = (x, z)
                break
        if spawn:
            break
    sx, sz = spawn or (0.0, 0.0)
    spawn_y = float(terrain_height(ter, sx, sz)) + 0.05

    heights = [round(float(v), 3) for v in ter["grid"].ravel()]
    top = max(max(heights), max((max(s["tops"]) for s in shapes if s["type"] == "column"), default=0))
    size = 2 * fr.half
    d = {
        "format": "fpvmap", "version": 1, "title": place["title"], "author": "geomap (open data)",
        "licence": "Data: " + place["attribution"], "description": place["description"] + " " + place["attribution"],
        "outdoor": True, "surfaces": {"floor": "grass", "ceiling": "ceiling", "wall": "wall"}, "draw_shell": False,
        "room": {"size": [size, round(top + 40.0, 1), size], "center": [0.0, 0.0, 0.0]},
        "spawn": {"pos": [round(sx, 3), round(spawn_y, 3), round(sz, 3)], "yaw": 0.0},
        "ambient": 0.5, "turbulence_ms": 1.2, "lights": [], "walls": [], "items": items, "shapes": shapes,
        "indoor": [], "editor": {"wall_height": 2.6},
        "terrain": {"origin": [round(ter["origin"][0], 3), round(ter["origin"][1], 3)], "cell": ter["cell"],
                    "nx": ter["nx"], "nz": ter["nz"], "heights": heights, "material": "grass"},
    }
    REPORT["counts"]["shapes"] = len(shapes)
    REPORT["counts"]["items"] = len(items)
    REPORT["counts"]["terrain_cells"] = ter["nx"] * ter["nz"]
    REPORT["counts"]["columns"] = sum(1 for s in shapes if s["type"] == "column")

    # Aerial photo: the map square, north up (image top = local z -half).
    photo = Image.open(os.path.join(data, "ortho.jpg")).convert("RGB")
    if max(photo.size) > 4096:
        photo = photo.resize((4096, 4096), Image.LANCZOS)
    thumb = photo.resize((640, 640), Image.LANCZOS)
    with zipfile.ZipFile(out_path, "w", zipfile.ZIP_DEFLATED) as zf:
        zf.writestr("map.json", json.dumps(d, separators=(",", ":")))
        b = io.BytesIO()
        photo.save(b, "JPEG", quality=90)
        zf.writestr("ground.jpg", b.getvalue())
        b = io.BytesIO()
        thumb.save(b, "PNG")
        zf.writestr("thumbnail.png", b.getvalue())
    REPORT["frame"] = {"crs": place["crs"], "center": place["center"], "base": fr.base}
    if report_path:
        with open(report_path, "w") as f:
            json.dump(REPORT, f, indent=1)
    print(out_path, REPORT["counts"])


if __name__ == "__main__":
    main()
