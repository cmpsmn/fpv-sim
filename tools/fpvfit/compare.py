"""Compares a real log with its fpv-replay flight, channel by channel.

    python3 tools/fpvfit/compare.py REAL.csv SIM.csv [--from S] [--to S] [--json OUT]

Needs numpy and scipy. Both files are brought to 1 kHz on the log's clock. Rows:
rate tracking, motor activity, rpm, thrust (accelerometer), current and voltage.
Only acro frames with the throttle above 1150 us count.
"""
import argparse
import json

import numpy as np
from scipy.signal import butter, filtfilt

FS = 1000.0


def load(path, t):
    d = np.genfromtxt(path, delimiter=",", names=True)
    return {n: np.interp(t, d["t_s"], d[n]) for n in d.dtype.names}


def low(x, hz):
    b, a = butter(2, hz / (FS / 2))
    return filtfilt(b, a, x)


def band_rms(x, lo, hi, m):
    b, a = butter(2, [lo / (FS / 2), hi / (FS / 2)], "band")
    y = filtfilt(b, a, x)[m]
    return float(np.sqrt(np.mean(y ** 2)))


def compare(real_path, sim_path, t_from=None, t_to=None):
    span = np.genfromtxt(sim_path, delimiter=",", names=True, usecols=("t_s",))["t_s"]
    lo = max(span[0] + 1.0, t_from if t_from is not None else 0.0)
    hi = min(span[-1] - 0.2, t_to if t_to is not None else 1e9)
    t = np.arange(lo, hi, 1.0 / FS)
    r, s = load(real_path, t), load(sim_path, t)
    fly = (r["throttle_us"] > 1150) & (r["acro"] > 0.5) & (r["armed"] > 0.5)
    full = fly & (low(r["throttle_us"], 5) > 1850)
    cruise = fly & (np.abs(low(r["throttle_us"], 1) - 1430) < 80) & (np.abs(r["gyro_r"]) + np.abs(r["gyro_p"]) < 60)
    out = {"seconds": float(fly.sum() / FS)}
    mean4 = lambda d, k: sum(d[f"{k}{i}"] for i in range(4)) / 4
    for name, k in (("rpm", "rpm"), ("duty", "duty")):
        a, b = low(mean4(r, k), 10), low(mean4(s, k), 10)
        e = (b - a) / a
        out[name] = {"real": float(a[fly].mean()), "sim": float(b[fly].mean()), "rms_pct": float(100 * np.sqrt(np.mean(e[fly] ** 2))),
                     "cruise_pct": float(100 * e[cruise].mean()), "full_pct": float(100 * e[full].mean()) if full.sum() > 100 else None}
    for name, k in (("current", "current_a"), ("voltage", "vbat_v"), ("acc_z", "acc_z")):
        a, b = low(r[k], 5), low(s[k], 5)
        e = b - a
        out[name] = {"real": float(a[fly].mean()), "sim": float(b[fly].mean()), "rms": float(np.sqrt(np.mean(e[fly] ** 2))),
                     "cruise": [float(a[cruise].mean()), float(b[cruise].mean())],
                     "full": [float(a[full].mean()), float(b[full].mean())] if full.sum() > 100 else None}
    for ax in "rpy":
        a, b = low(r["gyro_" + ax], 30), low(s["gyro_" + ax], 30)
        out["gyro_" + ax] = {"rms": float(np.sqrt(np.mean((a - b)[fly] ** 2))),
                             "shake_real": band_rms(r["gyro_" + ax], 8, 80, fly), "shake_sim": band_rms(s["gyro_" + ax], 8, 80, fly)}
    mix = {"r": (-1, -1, 1, 1), "p": (1, -1, 1, -1), "y": (1, -1, -1, 1)}
    for ax, m in mix.items():
        a = sum(c * r[f"duty{i}"] for i, c in enumerate(m)) / 4
        b = sum(c * s[f"duty{i}"] for i, c in enumerate(m)) / 4
        out["mix_" + ax] = {"real": band_rms(a, 0.5, 30, fly), "sim": band_rms(b, 0.5, 30, fly),
                            "mean": [float(a[cruise].mean()), float(b[cruise].mean())]}
    return out


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("real")
    ap.add_argument("sim")
    ap.add_argument("--from", dest="lo", type=float)
    ap.add_argument("--to", dest="hi", type=float)
    ap.add_argument("--json")
    a = ap.parse_args()
    res = compare(a.real, a.sim, a.lo, a.hi)
    if a.json:
        json.dump(res, open(a.json, "w"), indent=1)
    for k, v in res.items():
        if isinstance(v, dict):
            print(f"{k:9s}", "  ".join(f"{n} {x:.4g}" if isinstance(x, float) else f"{n} " + "/".join(f"{y:.4g}" for y in x)
                                      for n, x in v.items() if x is not None))
        else:
            print(k, round(v, 1))
