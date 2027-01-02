"""Shared helpers: the map's local frame, raster sampling, polygons to convex pieces."""
import json
import math

import numpy as np
import rasterio
import shapely
from pyproj import Transformer
from shapely.geometry import Polygon, MultiPolygon, box as sbox
from shapely.ops import unary_union


class Frame:
    """Local metres: x east, z south (Godot's -z is north), y up from `base` (m a.s.l.)."""

    def __init__(self, place, base=0.0):
        self.cx, self.cy = place["center"]
        self.half = place["size"] / 2
        self.crs = place["crs"]
        self.base = base

    def to_local(self, e, n):
        return np.asarray(e) - self.cx, -(np.asarray(n) - self.cy)

    def to_world(self, x, z):
        return np.asarray(x) + self.cx, self.cy - np.asarray(z)

    def square(self, margin=0.0):
        h = self.half + margin
        return sbox(self.cx - h, self.cy - h, self.cx + h, self.cy + h)


class Raster:
    """A height raster sampled at points given in the place's CRS (bilinear)."""

    def __init__(self, path, place_crs):
        r = rasterio.open(path)
        self.a = r.read(1).astype(np.float64)
        nod = r.nodata
        if nod is not None:
            self.a[self.a == nod] = np.nan
        self.a[(self.a < -500) | (self.a > 9000)] = np.nan
        self.t = r.transform
        self.inv = ~r.transform
        self.res = abs(r.transform.a)
        self.tr = None if r.crs.to_string() == place_crs or r.crs.to_epsg() == int(place_crs.split(":")[1]) \
            else Transformer.from_crs(place_crs, r.crs, always_xy=True)

    def sample(self, e, n):
        e = np.asarray(e, dtype=np.float64)
        n = np.asarray(n, dtype=np.float64)
        if self.tr is not None:
            e, n = self.tr.transform(e, n)
        col, row = self.inv * (e, n)
        col = np.asarray(col) - 0.5
        row = np.asarray(row) - 0.5
        c0 = np.clip(np.floor(col).astype(int), 0, self.a.shape[1] - 2)
        r0 = np.clip(np.floor(row).astype(int), 0, self.a.shape[0] - 2)
        fc = np.clip(col - c0, 0, 1)
        fr = np.clip(row - r0, 0, 1)
        a = self.a
        return (a[r0, c0] * (1 - fc) * (1 - fr) + a[r0, c0 + 1] * fc * (1 - fr)
                + a[r0 + 1, c0] * (1 - fc) * fr + a[r0 + 1, c0 + 1] * fc * fr)


def grid_in(poly, step):
    """Points on a `step` grid inside a polygon (place CRS)."""
    x0, y0, x1, y1 = poly.bounds
    xs = np.arange(x0 + step / 2, x1, step)
    ys = np.arange(y0 + step / 2, y1, step)
    if len(xs) == 0 or len(ys) == 0:
        return np.zeros((0, 2))
    XX, YY = np.meshgrid(xs, ys)
    pts = np.column_stack([XX.ravel(), YY.ravel()])
    inside = shapely.contains_xy(poly, pts[:, 0], pts[:, 1])
    return pts[inside]


def polygons(geom):
    if geom is None or geom.is_empty:
        return []
    if isinstance(geom, Polygon):
        return [geom]
    if isinstance(geom, MultiPolygon):
        return list(geom.geoms)
    return [g for g in getattr(geom, "geoms", []) if isinstance(g, Polygon)]


def _convex(coords):
    n = len(coords)
    sign = 0
    for i in range(n):
        a, b, c = coords[i], coords[(i + 1) % n], coords[(i + 2) % n]
        cr = (b[0] - a[0]) * (c[1] - b[1]) - (b[1] - a[1]) * (c[0] - b[0])
        if abs(cr) < 1e-9:
            continue
        s = 1 if cr > 0 else -1
        if sign == 0:
            sign = s
        elif s != sign:
            return False
    return True


def convex_pieces(poly, max_pts=16):
    """Splits a polygon (holes allowed) into convex pieces of at most `max_pts` corners:
    constrained Delaunay triangles, then neighbours merged while the union stays convex
    (Hertel-Mehlhorn). Returns lists of (x, y) corners, counter-clockwise."""
    poly = shapely.make_valid(poly)
    out = []
    for p in polygons(poly):
        p = p.simplify(0.05)
        if p.area < 0.05:
            continue
        tris = [list(shapely.geometry.polygon.orient(t, 1.0).exterior.coords)[:-1]
                for t in shapely.constrained_delaunay_triangles(p).geoms if t.area > 1e-4]
        pieces = [[tuple(map(float, c)) for c in t] for t in tris]
        merged = True
        while merged:
            merged = False
            edge_of = {}
            for idx, pc in enumerate(pieces):
                if pc is None:
                    continue
                for i in range(len(pc)):
                    a, b = pc[i], pc[(i + 1) % len(pc)]
                    key = (min(a, b), max(a, b))
                    edge_of.setdefault(key, []).append((idx, i))
            # Longest shared edges first: fewer, rounder pieces.
            shared = sorted((k for k, v in edge_of.items() if len(v) == 2),
                            key=lambda k: -math.dist(k[0], k[1]))
            for key in shared:
                (ia, ea), (ib, eb) = edge_of[key]
                A, B = pieces[ia], pieces[ib]
                if A is None or B is None or ia == ib:
                    continue
                if (A[ea], A[(ea + 1) % len(A)]) not in ((key[0], key[1]), (key[1], key[0])):
                    continue
                # A's edge ea runs a->b; B has it as b->a. Join: A from b round to a, then B's rest.
                a, b = A[ea], A[(ea + 1) % len(A)]
                ja = B.index(b)
                ra = [A[(ea + 1 + k) % len(A)] for k in range(len(A))]  # starts at b, ends at a
                rb = [B[(ja + 2 + k) % len(B)] for k in range(len(B) - 2)]  # B without a, b
                cand = ra + rb
                if len(cand) <= max_pts and _convex(cand) and Polygon(cand).is_valid:
                    pieces[ia] = cand
                    pieces[ib] = None
                    merged = True
                    break
        for pc in pieces:
            if pc is None:
                continue
            q = Polygon(pc)
            if q.area < 0.01:
                continue
            q = shapely.geometry.polygon.orient(q, 1.0)
            out.append([tuple(c) for c in list(q.exterior.coords)[:-1]])
    return out


def min_rect_axes(poly):
    """Unit axes (u along the longest side) and centre of the minimum area rectangle."""
    r = poly.minimum_rotated_rectangle
    c = list(r.exterior.coords)[:4]
    e1 = np.subtract(c[1], c[0])
    e2 = np.subtract(c[2], c[1])
    if np.linalg.norm(e2) > np.linalg.norm(e1):
        e1, e2 = e2, e1
    u = e1 / (np.linalg.norm(e1) + 1e-12)
    v = np.array([-u[1], u[0]])
    ctr = np.array(r.centroid.coords[0])
    return u, v, ctr, float(np.linalg.norm(e1)), float(np.linalg.norm(e2))


def osm_geoms(osm_json):
    """OSM API JSON -> (nodes {id: (lon, lat, tags)}, ways [(tags, [(lon, lat)], closed)],
    multipolygon relations [(tags, outer rings, inner rings)])."""
    nodes = {}
    ways = {}
    rels = []
    for e in osm_json["elements"]:
        if e["type"] == "node":
            nodes[e["id"]] = (e["lon"], e["lat"], e.get("tags", {}))
        elif e["type"] == "way":
            ways[e["id"]] = e
        elif e["type"] == "relation":
            rels.append(e)
    out_ways = []
    for w in ways.values():
        pts = [nodes[n][:2] for n in w["nodes"] if n in nodes]
        if len(pts) >= 2:
            out_ways.append((w.get("tags", {}), pts, w["nodes"][0] == w["nodes"][-1], w["id"]))
    out_rels = []
    for r in rels:
        t = r.get("tags", {})
        if t.get("type") != "multipolygon":
            continue
        outer, inner = [], []
        for m in r["members"]:
            if m["type"] == "way" and m["ref"] in ways:
                pts = [nodes[n][:2] for n in ways[m["ref"]]["nodes"] if n in nodes]
                (inner if m.get("role") == "inner" else outer).append(pts)
        out_rels.append((t, outer, inner))
    return nodes, out_ways, out_rels


def load_json(path):
    with open(path) as f:
        return json.load(f)
