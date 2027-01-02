#!/usr/bin/env python3
"""Downloads the open data for one place (see places/*.json) into a data folder.

    python3 tools/geomap/fetch.py tools/geomap/places/la_valle_pares_5.json DATA_DIR

Writes, in the place's projected CRS (metres) unless said otherwise:
  dtm.tif, dsm.tif    laser scan terrain and surface models (BEV ones stay in EPSG:3035)
  ortho.jpg + ortho.json   aerial photo over exactly the map square (north up)
  osm.json            OpenStreetMap data (API 0.6, JSON)
  wien/<layer>.json   Vienna open data layers (GeoJSON, EPSG:31256)

Only free, openly licensed sources. Nothing from Google (its terms forbid deriving
geometry from Street View, Earth or 3D Tiles).
"""
import json
import math
import os
import sys
import time
import urllib.parse
import urllib.request

import numpy as np
from PIL import Image
from pyproj import Transformer

UA = {"User-Agent": "fpv-sim-geomap/0.1"}
MARGIN = 20.0  # metres of raster data beyond the map square (for smoothing and checks)


def get(url, path=None, tries=5, wait=4.0, timeout=180):
    for i in range(tries):
        try:
            req = urllib.request.Request(url, headers=UA)
            data = urllib.request.urlopen(req, timeout=timeout).read()
            if path:
                with open(path, "wb") as f:
                    f.write(data)
            return data
        except Exception as e:  # servers here answer 500 now and then
            if i == tries - 1:
                raise
            print("  retry after", e)
            time.sleep(wait * (i + 1))


def square(place, margin=0.0):
    cx, cy = place["center"]
    h = place["size"] / 2 + margin
    return cx - h, cy - h, cx + h, cy + h


def lonlat_box(place, margin=0.0):
    t = Transformer.from_crs(place["crs"], 4326, always_xy=True)
    x0, y0, x1, y1 = square(place, margin)
    lons, lats = zip(*[t.transform(x, y) for x in (x0, x1) for y in (y0, y1)])
    return min(lons), min(lats), max(lons), max(lats)


def wcs_bz(src, place, out):
    x0, y0, x1, y1 = square(place, MARGIN)
    url = ("https://geoservices9.civis.bz.it/geoserver/ows?service=WCS&version=2.0.1&request=GetCoverage"
           f"&coverageId={src['coverage']}&format=image/tiff&subset=E({x0},{x1})&subset=N({y0},{y1})")
    get(url, out)


def bev_cog(src, place, out):
    """Windowed read of the BEV's Austria-wide 1 m laser scan rasters (cloud optimised)."""
    import rasterio
    from rasterio.windows import from_bounds
    t = Transformer.from_crs(place["crs"], 3035, always_xy=True)
    x0, y0, x1, y1 = square(place, MARGIN)
    xs, ys = zip(*[t.transform(x, y) for x in (x0, x1) for y in (y0, y1)])
    url = (f"https://data.bev.gv.at/download/ALS/{src['product']}/{src['epoch']}/"
           f"ALS_{src['product']}_CRS3035RES50000m{src['tile']}.tif")
    with rasterio.Env(GDAL_DISABLE_READDIR_ON_OPEN="EMPTY_DIR", GDAL_HTTP_MAX_RETRY=4):
        with rasterio.open("/vsicurl/" + url) as r:
            w = from_bounds(min(xs) - 2, min(ys) - 2, max(xs) + 2, max(ys) + 2, r.transform).round_offsets().round_lengths()
            a = r.read(1, window=w)
            prof = r.profile.copy()
            for k in ("blockxsize", "blockysize", "tiled"):
                prof.pop(k, None)
            prof.update(driver="GTiff", width=a.shape[1], height=a.shape[0], transform=r.window_transform(w),
                        compress="deflate")
            with rasterio.open(out, "w", **prof) as o:
                o.write(a, 1)


def wms_bz(src, place, out):
    x0, y0, x1, y1 = square(place)
    px = src.get("px", 2000)
    url = ("https://geoservices.buergernetz.bz.it/mapproxy/p_bz-Orthoimagery/ows?SERVICE=WMS&VERSION=1.1.1"
           f"&REQUEST=GetMap&FORMAT=image/jpeg&LAYERS={src['layer']}&SRS={place['crs']}&STYLES="
           f"&WIDTH={px}&HEIGHT={px}&BBOX={x0},{y0},{x1},{y1}")
    get(url, out)


def basemap_at(src, place, out):
    """basemap.at aerial photo tiles (web mercator), resampled onto the map square."""
    z = src.get("zoom", 19)
    n = 2 ** z
    lon0, lat0, lon1, lat1 = lonlat_box(place, 5)
    tx = lambda lon: (lon + 180) / 360 * n
    ty = lambda lat: (1 - math.asinh(math.tan(math.radians(lat))) / math.pi) / 2 * n
    X0, X1, Y0, Y1 = int(tx(lon0)), int(tx(lon1)), int(ty(lat1)), int(ty(lat0))
    tiles = os.path.join(os.path.dirname(out), "tiles")
    os.makedirs(tiles, exist_ok=True)
    big = Image.new("RGB", ((X1 - X0 + 1) * 256, (Y1 - Y0 + 1) * 256))
    for X in range(X0, X1 + 1):
        for Y in range(Y0, Y1 + 1):
            p = os.path.join(tiles, f"{z}_{X}_{Y}.jpg")
            if not os.path.exists(p):
                get(f"https://mapsneu.wien.gv.at/basemap/bmaporthofoto30cm/normal/google3857/{z}/{Y}/{X}.jpeg", p)
            big.paste(Image.open(p), ((X - X0) * 256, (Y - Y0) * 256))
    src_px = np.asarray(big)
    x0, y0, x1, y1 = square(place)
    res = 0.25
    W = int(round((x1 - x0) / res))
    xs = x0 + (np.arange(W) + 0.5) * res
    ys = y1 - (np.arange(W) + 0.5) * res
    XX, YY = np.meshgrid(xs, ys)
    lo, la = Transformer.from_crs(place["crs"], 4326, always_xy=True).transform(XX, YY)
    px = (tx(lo) - X0) * 256
    py = ((1 - np.arcsinh(np.tan(np.radians(la))) / np.pi) / 2 * n - Y0) * 256
    img = src_px[np.clip(py.astype(int), 0, src_px.shape[0] - 1), np.clip(px.astype(int), 0, src_px.shape[1] - 1)]
    Image.fromarray(img).save(out, quality=92)


def osm(place, out):
    lon0, lat0, lon1, lat1 = lonlat_box(place, 30)
    get(f"https://api.openstreetmap.org/api/0.6/map.json?bbox={lon0:.6f},{lat0:.6f},{lon1:.6f},{lat1:.6f}", out)


def wien(place, folder):
    os.makedirs(folder, exist_ok=True)
    x0, y0, x1, y1 = square(place, MARGIN)
    for layer in place.get("wien_layers", []):
        url = ("https://data.wien.gv.at/daten/geo?service=WFS&request=GetFeature&version=1.0.0"
               f"&typeName=ogdwien:{layer}&srsName=EPSG:31256&outputFormat=json&bbox={x0},{y0},{x1},{y1},EPSG:31256")
        data = None
        for i in range(6):
            try:
                data = get(url, tries=3)
                json.loads(data)
                break
            except Exception as e:  # the city's server often answers 500 or an HTML page
                data = None
                time.sleep(8)
        if data is None:
            print("  wien", layer, "FAILED (left out)")
            continue
        with open(os.path.join(folder, layer + ".json"), "wb") as f:
            f.write(data)
        print("  wien", layer, len(json.loads(data)["features"]))
        time.sleep(3)


def main():
    place = json.load(open(sys.argv[1]))
    out = sys.argv[2]
    os.makedirs(out, exist_ok=True)
    for key in ("dtm", "dsm"):
        path = os.path.join(out, key + ".tif")
        if not os.path.exists(path):
            print("fetch", key)
            {"wcs_bz": wcs_bz, "bev_cog": bev_cog}[place[key]["kind"]](place[key], place, path)
    path = os.path.join(out, "ortho.jpg")
    if not os.path.exists(path):
        print("fetch ortho")
        {"wms_bz": wms_bz, "basemap_at": basemap_at}[place["ortho"]["kind"]](place["ortho"], place, path)
        json.dump({"bbox": square(place), "crs": place["crs"]}, open(os.path.join(out, "ortho.json"), "w"))
    path = os.path.join(out, "osm.json")
    if not os.path.exists(path):
        print("fetch osm")
        osm(place, path)
    if place.get("wien_layers"):
        wien(place, os.path.join(out, "wien"))


if __name__ == "__main__":
    main()
