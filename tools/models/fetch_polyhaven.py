#!/usr/bin/env python3
"""Download the CC0 Poly Haven models that the maps use (run on a machine that can reach
polyhaven.com; the cloud build machines can't).

Reads tools/models/models.json and saves each model's 1k glTF with its textures to
  <src>/<polyhaven id>/
where <src> defaults to tools/models/src (kept out of git). Then run
  tools/models/build_models.sh
to turn them into the game's flat-colour meshes and collision hulls.

Usage: python3 tools/models/fetch_polyhaven.py [--src DIR] [--res 1k] [ids...]
"""
import argparse
import json
import os
import sys
import urllib.request

API = "https://api.polyhaven.com"
UA = "fpv-sim-model-fetch/1.0"
HERE = os.path.dirname(os.path.abspath(__file__))


def get(url: str) -> bytes:
    req = urllib.request.Request(url, headers={"User-Agent": UA})
    with urllib.request.urlopen(req, timeout=60) as r:
        return r.read()


def save(url: str, path: str) -> None:
    if os.path.exists(path) and os.path.getsize(path) > 0:
        return
    os.makedirs(os.path.dirname(path), exist_ok=True)
    data = get(url)
    with open(path + ".part", "wb") as f:
        f.write(data)
    os.replace(path + ".part", path)


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--src", default=os.path.join(HERE, "src"))
    ap.add_argument("--res", default="1k")
    ap.add_argument("ids", nargs="*", help="Poly Haven ids (default: all in models.json)")
    a = ap.parse_args()
    with open(os.path.join(HERE, "models.json")) as f:
        manifest = json.load(f)
    ids = a.ids or sorted({m["polyhaven"] for m in manifest["models"].values()})
    failed = []
    for pid in ids:
        try:
            files = json.loads(get(f"{API}/files/{pid}"))
            g = files["gltf"].get(a.res) or next(iter(files["gltf"].values()))
            g = g["gltf"]
            out = os.path.join(a.src, pid)
            name = os.path.basename(g["url"])
            # Only what the build needs: the glTF, its buffers and the base colour and
            # roughness maps (the flat colours come from their averages).
            for rel, inc in g.get("include", {}).items():
                low = rel.lower()
                if low.endswith(".bin") or "diff" in low or "rough" in low or "arm" in low:
                    save(inc["url"], os.path.join(out, rel))
            save(g["url"], os.path.join(out, name))
            print(f"ok   {pid} -> {os.path.join(out, name)}")
        except Exception as e:  # keep going, report at the end
            print(f"FAIL {pid}: {e}")
            failed.append(pid)
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
