"""Minimal Betaflight blackbox (.BBL, data version 2) decoder: I/P/S/E frames.
Prints a per-log summary of time, current, voltage, throttle and motors."""
import sys


def s_ext(v, bits):
    m = 1 << (bits - 1)
    v &= (1 << bits) - 1
    return v - (1 << bits) if v & m else v


class Reader:
    def __init__(self, data, pos, end):
        self.d, self.p, self.end = data, pos, end
        self.nib = None

    def byte(self):
        if self.p >= self.end:
            raise EOFError
        b = self.d[self.p]
        self.p += 1
        return b

    def uvb(self):
        r, sh = 0, 0
        for _ in range(5):
            b = self.byte()
            r |= (b & 0x7F) << sh
            if not b & 0x80:
                return r
            sh += 7
        raise ValueError("bad vb")

    def svb(self):
        u = self.uvb()
        return (u >> 1) ^ -(u & 1)

    def tag2_3s32(self):
        lead = self.byte()
        sel = lead >> 6
        if sel == 0:
            return [s_ext((lead >> 4) & 3, 2), s_ext((lead >> 2) & 3, 2), s_ext(lead & 3, 2)]
        if sel == 1:
            b = self.byte()
            return [s_ext(lead & 0xF, 4), s_ext(b >> 4, 4), s_ext(b & 0xF, 4)]
        if sel == 2:
            b1, b2 = self.byte(), self.byte()
            return [s_ext(lead & 0x3F, 6), s_ext(b1 & 0x3F, 6), s_ext(b2 & 0x3F, 6)]
        out = []
        for _ in range(3):
            code = lead & 3
            lead >>= 2
            n = code + 1
            v = 0
            for k in range(n):
                v |= self.byte() << (8 * k)
            out.append(s_ext(v, 8 * n))
        return out

    def tag8_4s16(self):
        sel = self.byte()
        out = []
        nib = 0
        buf = 0
        for _ in range(4):
            t = sel & 3
            sel >>= 2
            if t == 0:
                out.append(0)
            elif t == 1:
                if nib == 0:
                    buf = self.byte()
                    out.append(s_ext(buf >> 4, 4))
                    nib = 1
                else:
                    out.append(s_ext(buf & 0xF, 4))
                    nib = 0
            elif t == 2:
                if nib == 0:
                    out.append(s_ext(self.byte(), 8))
                else:
                    c = self.byte()
                    out.append(s_ext(((buf & 0xF) << 4) | (c >> 4), 8))
                    buf = c
            else:
                if nib == 0:
                    c1, c2 = self.byte(), self.byte()
                    out.append(s_ext((c1 << 8) | c2, 16))
                else:
                    c1, c2 = self.byte(), self.byte()
                    out.append(s_ext(((buf & 0xF) << 12) | (c1 << 4) | (c2 >> 4), 16))
                    buf = c2
        return out

    def tag8_8svb(self, count):
        if count == 1:
            return [self.svb()]
        hdr = self.byte()
        out = []
        for i in range(count):
            out.append(self.svb() if hdr & (1 << i) else 0)
        return out


def read_fields(r, enc):
    vals = [0] * len(enc)
    i = 0
    n = len(enc)
    while i < n:
        e = enc[i]
        if e == 0:
            vals[i] = r.svb(); i += 1
        elif e == 1:
            vals[i] = r.uvb(); i += 1
        elif e == 3:
            vals[i] = -s_ext(r.uvb(), 14); i += 1
        elif e == 9:
            vals[i] = 0; i += 1
        elif e == 6:
            j = i
            while j < n and enc[j] == 6 and j - i < 8:
                j += 1
            vals[i:j] = r.tag8_8svb(j - i); i = j
        elif e == 7:
            j = i
            while j < n and enc[j] == 7 and j - i < 3:
                j += 1
            vals[i:j] = r.tag2_3s32()[: j - i]; i = j
        elif e == 8:
            j = i
            while j < n and enc[j] == 8 and j - i < 4:
                j += 1
            vals[i:j] = r.tag8_4s16()[: j - i]; i = j
        else:
            raise ValueError("encoding %d" % e)
    return vals


def summarize(data, start, end, idx):
    # headers
    hdr = {}
    p = start
    while p < end and data[p] == ord('H'):
        e = data.index(b"\n", p)
        line = data[p + 2:e].decode("latin1")
        k, _, v = line.partition(":")
        hdr[k] = v
        p = e + 1
    names = hdr["Field I name"].split(",")
    ienc = list(map(int, hdr["Field I encoding"].split(",")))
    ipred = list(map(int, hdr["Field I predictor"].split(",")))
    penc = list(map(int, hdr["Field P encoding"].split(",")))
    ppred = list(map(int, hdr["Field P predictor"].split(",")))
    senc = list(map(int, hdr["Field S encoding"].split(",")))
    sname = hdr["Field S name"].split(",")
    minmotor = int(hdr["motorOutput"].split(",")[0])
    vbatref = int(hdr["vbatref"])
    ix = {n: i for i, n in enumerate(names)}
    m0 = ix.get("motor[0]")
    prev = prev2 = None
    rows = []
    slow = {}
    events = []
    r = Reader(data, p, end)
    bad = 0
    while r.p < end:
        fp = r.p
        try:
            t = chr(r.byte())
            if t == 'I':
                v = read_fields(r, ienc)
                for i, pr in enumerate(ipred):
                    if pr == 9:
                        v[i] += vbatref
                    elif pr == 11:
                        v[i] += minmotor
                    elif pr == 5:
                        v[i] += v[m0]
                prev = prev2 = v
                rows.append((v, dict(slow)))
            elif t == 'P':
                if prev is None:
                    raise ValueError("P before I")
                d = read_fields(r, penc)
                v = [0] * len(d)
                for i, pr in enumerate(ppred):
                    if pr == 0:
                        v[i] = d[i]
                    elif pr == 1:
                        v[i] = prev[i] + d[i]
                    elif pr == 2:
                        v[i] = 2 * prev[i] - prev2[i] + d[i]
                    elif pr == 3:
                        s = prev[i] + prev2[i]
                        v[i] = int(s / 2) + d[i]
                    elif pr == 6:
                        v[i] = prev[i] + 1 + d[i]
                    elif pr == 5:
                        v[i] = v[m0] + d[i]
                    elif pr == 11:
                        v[i] = minmotor + d[i]
                    elif pr == 9:
                        v[i] = vbatref + d[i]
                    else:
                        raise ValueError("pred %d" % pr)
                prev2, prev = prev, v
                rows.append((v, dict(slow)))
            elif t == 'S':
                sv = read_fields(r, senc)
                slow = dict(zip(sname, sv))
            elif t == 'E':
                et = r.byte()
                if et == 255:
                    events.append("end")
                    break
                elif et == 0:
                    r.uvb()
                elif et == 14:
                    r.uvb(); r.uvb(); events.append("resume")
                    prev = prev2 = None
                elif et == 15:  # disarm
                    r.uvb(); events.append("disarm")
                elif et == 30:  # flight mode
                    r.uvb(); r.uvb()
                else:
                    raise ValueError("event %d" % et)
            else:
                raise ValueError("frame %r" % t)
        except EOFError:
            break
        except ValueError:
            bad += 1
            prev = prev2 = None
            # resync on next I frame marker
            nxt = data.find(b"I", fp + 1, end)
            if nxt < 0:
                break
            r.p = nxt
    if not rows:
        print(f"log {idx}: no frames")
        return
    ti, ci, vi, thr = ix["time"], ix["amperageLatest"], ix["vbatLatest"], ix["rcCommand[3]"]
    mot = [ix["motor[%d]" % k] for k in range(4)]
    erpm = [ix["eRPM[%d]" % k] for k in range(4)] if "eRPM[0]" in ix else []
    # keep frames with monotonic time
    clean = []
    last = None
    for v, s in rows:
        if last is not None and not (0 < v[ti] - last < 2_000_000):
            if v[ti] <= last:
                continue
        clean.append((v, s))
        last = v[ti]
    t0, t1 = clean[0][0][ti], clean[-1][0][ti]
    mah = 0.0
    fly_t = 0.0
    fly_mah = 0.0
    cur_sum = thr_sum = mot_sum = rpm_sum = 0.0
    n_fly = 0
    vb_fly = []
    for (a, _), (b, sb) in zip(clean, clean[1:]):
        dt = (b[ti] - a[ti]) / 1e6
        if dt <= 0 or dt > 0.5:
            continue
        amps = b[ci] / 100.0
        mah += amps * dt / 3.6
        armed = (sb.get("flightModeFlags", 0) & 1) == 1
        flying = b[thr] > 1150
        if flying:
            fly_t += dt
            fly_mah += amps * dt / 3.6
            cur_sum += amps * dt
            thr_sum += (b[thr] - 1000) / 10.0 * dt
            mot_sum += sum((b[m] - minmotor) / (2047 - minmotor) for m in mot) / 4 * dt
            if erpm:
                rpm_sum += sum(b[e] * 100 / 6 for e in erpm) / 4 * dt
            vb_fly.append(b[vi] / 100.0)
            n_fly += 1
    vstart = clean[0][0][vi] / 100.0
    vend = clean[-1][0][vi] / 100.0
    line = (f"log {idx:2}: dur {(t1 - t0) / 1e6:6.1f} s, throttle>15% {fly_t:6.1f} s, "
            f"mAh {mah:6.1f} (flying {fly_mah:6.1f}), Vbat {vstart:5.2f}->{vend:5.2f}")
    if fly_t > 0:
        line += (f", fly avg I {cur_sum / fly_t:5.2f} A, thr {thr_sum / fly_t:4.1f}%, "
                 f"motor {100 * mot_sum / fly_t:4.1f}%")
        if erpm:
            line += f", rpm {rpm_sum / fly_t:6.0f}"
        line += f", Vfly min {min(vb_fly):5.2f}"
    line += f", frames {len(clean)}, resyncs {bad}, events {','.join(sorted(set(events)))}"
    print(line)


def main(path):
    data = open(path, "rb").read()
    marker = b"H Product:Blackbox flight data recorder by Nicholas Sherlock"
    starts = []
    p = data.find(marker)
    while p >= 0:
        starts.append(p)
        p = data.find(marker, p + 1)
    # trailing erased flash is 0xFF
    tail = len(data)
    while tail > 0 and data[tail - 1] == 0xFF:
        tail -= 1
    print(f"{len(starts)} logs, {tail} bytes used of {len(data)}")
    for i, s in enumerate(starts):
        e = starts[i + 1] if i + 1 < len(starts) else tail
        summarize(data, s, e, i + 1)


if __name__ == "__main__":
    main(sys.argv[1])
