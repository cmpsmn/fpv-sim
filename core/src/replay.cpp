#include "fpv/replay.hpp"

#include <algorithm>
#include <cmath>
#include <fstream>
#include <map>
#include <numeric>
#include <sstream>

#include "fpv/battery.hpp"
#include "fpv/powertrain.hpp"

namespace fpv {

namespace {

double kRho = airDensity(21.0, 0.0);
double kReplayTempC = 21.0;
double kReplayPackTempC = 21.0;

std::vector<std::string> splitCsv(const std::string& line) {
    std::vector<std::string> out;
    std::stringstream ss(line);
    std::string cell;
    while (std::getline(ss, cell, ',')) {
        out.push_back(cell);
    }
    return out;
}

/// State of charge whose open-circuit voltage is `v_cell`.
double socForCellVoltage(Chemistry chem, double v_cell) {
    double lo = 0.0;
    double hi = 1.0;
    for (int i = 0; i < 50; ++i) {
        const double mid = 0.5 * (lo + hi);
        (Battery::cellOcv(chem, mid) < v_cell ? lo : hi) = mid;
    }
    return 0.5 * (lo + hi);
}

/// First-order low-pass, run forward over a series sampled at times `t`.
std::vector<double> lowPass(const std::vector<double>& x, const std::vector<double>& t, double cutoff_hz) {
    std::vector<double> y(x.size());
    if (x.empty()) {
        return y;
    }
    const double tau = 1.0 / (2.0 * kPi * cutoff_hz);
    y[0] = x[0];
    for (std::size_t i = 1; i < x.size(); ++i) {
        const double dt = std::clamp(t[i] - t[i - 1], 0.0, 0.05);
        const double a = dt / (tau + dt);
        y[i] = y[i - 1] + a * (x[i] - y[i - 1]);
    }
    return y;
}

/// Same filter run backwards: together with lowPass, a zero-phase filter.
std::vector<double> zeroPhase(const std::vector<double>& x, const std::vector<double>& t, double cutoff_hz) {
    std::vector<double> f = lowPass(x, t, cutoff_hz);
    std::reverse(f.begin(), f.end());
    std::vector<double> tr(t.rbegin(), t.rend());
    for (double& v : tr) {
        v = -v;
    }
    std::vector<double> b = lowPass(f, tr, cutoff_hz);
    std::reverse(b.begin(), b.end());
    return b;
}

}  // namespace

void setReplayAtmosphere(double temperature_c, double elevation_m, double pack_temp_c) {
    kRho = airDensity(temperature_c, elevation_m);
    kReplayTempC = temperature_c;
    kReplayPackTempC = pack_temp_c;
}

void setReplayAtmosphere(double temperature_c, double elevation_m) {
    setReplayAtmosphere(temperature_c, elevation_m, temperature_c);
}

bool loadLogCsv(const std::string& path, FlightLog& log, std::string& error) {
    std::ifstream f(path);
    if (!f) {
        error = "cannot open " + path;
        return false;
    }
    std::string line;
    if (!std::getline(f, line)) {
        error = path + ": empty";
        return false;
    }
    std::map<std::string, std::size_t> col;
    const auto names = splitCsv(line);
    for (std::size_t i = 0; i < names.size(); ++i) {
        col[names[i]] = i;
    }
    const char* required[] = {"t_s", "armed", "throttle_us", "gyro_r", "gyro_p", "gyro_y", "acc_x", "acc_y", "acc_z",
                              "duty0", "duty1", "duty2", "duty3", "rpm0", "rpm1", "rpm2", "rpm3", "vbat_v", "current_a"};
    for (const char* r : required) {
        if (!col.count(r)) {
            error = path + ": missing column " + r;
            return false;
        }
    }
    log.name = path.substr(path.find_last_of('/') + 1);
    log.samples.clear();
    log.has_attitude = col.count("quat_x") && col.count("rc_r") && col.count("baro_m") && col.count("acro");
    while (std::getline(f, line)) {
        const auto c = splitCsv(line);
        if (c.size() < names.size()) {
            continue;
        }
        auto num = [&](const char* k) { return std::atof(c[col[k]].c_str()); };
        LogSample s;
        s.t = num("t_s");
        s.armed = num("armed") > 0.5;
        s.throttle_us = num("throttle_us");
        s.gyro_dps = {num("gyro_r"), num("gyro_p"), num("gyro_y")};
        s.acc_g = {num("acc_x"), num("acc_y"), num("acc_z")};
        for (int m = 0; m < kMotorCount; ++m) {
            const std::string i = std::to_string(m);
            s.duty[static_cast<std::size_t>(m)] = std::atof(c[col["duty" + i]].c_str());
            s.rpm[static_cast<std::size_t>(m)] = std::atof(c[col["rpm" + i]].c_str());
        }
        s.vbat = num("vbat_v");
        s.current = num("current_a");
        if (log.has_attitude) {
            s.rc = {num("rc_r"), num("rc_p"), num("rc_y")};
            const Vec3 q{num("quat_x"), num("quat_y"), num("quat_z")};
            // Forward-left-up body and north-west-up world to FRD and NED: y and z flip.
            s.attitude = Quat{std::sqrt(std::max(0.0, 1.0 - q.norm2())), q.x, -q.y, -q.z}.normalized();
            s.baro_m = num("baro_m");
            s.acro = num("acro") > 0.5;
        }
        log.samples.push_back(s);
    }
    if (log.samples.empty()) {
        error = path + ": no rows";
        return false;
    }
    return true;
}

FlightLog decimate(const FlightLog& log, int step) {
    FlightLog out;
    out.name = log.name;
    for (std::size_t i = 0; i < log.samples.size(); i += static_cast<std::size_t>(std::max(step, 1))) {
        out.samples.push_back(log.samples[i]);
    }
    return out;
}

bool isFlying(const LogSample& s) {
    if (!s.armed || s.throttle_us < 1150.0) {
        return false;
    }
    return std::all_of(s.rpm.begin(), s.rpm.end(), [](double r) { return r > 3000.0; });
}

ThrustCheck checkThrust(const DroneParams& p, const std::vector<FlightLog>& logs) {
    ThrustCheck c;
    const double mg = p.totalMass() * kGravity;
    double model = 0.0;
    double measured = 0.0;
    for (const FlightLog& log : logs) {
        for (const LogSample& s : log.samples) {
            if (!isFlying(s)) {
                continue;
            }
            for (double rpm : s.rpm) {
                model += propForces(p.prop, rpmToRadS(rpm), 0.0, kRho).thrust_n;
            }
            measured += mg * s.acc_g.z;
            ++c.samples;
        }
    }
    c.model_over_measured = measured > 0.0 ? model / measured : 0.0;
    return c;
}

PowertrainCheck checkPowertrain(const DroneParams& p, const std::vector<FlightLog>& logs, double current_scale) {
    PowertrainCheck c;
    double rpm_sq = 0.0;
    double rpm_sum = 0.0;
    long rpm_n = 0;
    double i_sq = 0.0;
    double i_sum = 0.0;
    constexpr double kWarmup = 0.3;  // s after the replay (re)starts at the logged rpm
    constexpr double kMaxSub = 0.001;
    for (const FlightLog& log : logs) {
        std::array<MotorEsc, kMotorCount> motors{MotorEsc(p.motor, p.esc, p.prop), MotorEsc(p.motor, p.esc, p.prop),
                                                 MotorEsc(p.motor, p.esc, p.prop), MotorEsc(p.motor, p.esc, p.prop)};
        for (MotorEsc& m : motors) {
            m.setAmbient(kReplayTempC);
        }
        double started = -1.0;
        const auto& ss = log.samples;
        for (std::size_t k = 0; k + 1 < ss.size(); ++k) {
            const LogSample& s = ss[k];
            if (!isFlying(s)) {
                started = -1.0;
                continue;
            }
            if (started < 0.0) {
                for (int m = 0; m < kMotorCount; ++m) {
                    motors[static_cast<std::size_t>(m)].setOmega(rpmToRadS(s.rpm[static_cast<std::size_t>(m)]));
                }
                started = s.t;
            }
            // Compare the model now with the log now.
            if (s.t - started >= kWarmup) {
                double bus = p.avionics_current_a;
                for (int m = 0; m < kMotorCount; ++m) {
                    const auto mi = static_cast<std::size_t>(m);
                    const double model_rpm = radSToRpm(motors[mi].omega());
                    const double e = (model_rpm - s.rpm[mi]) / s.rpm[mi];
                    rpm_sq += e * e;
                    rpm_sum += e;
                    ++rpm_n;
                    bus += motors[mi].busCurrent();
                }
                const double logged = std::max(current_scale * s.current, 0.5);
                const double e = (bus - logged) / logged;
                i_sq += e * e;
                i_sum += e;
                ++c.samples;
            }
            // Advance to the next sample with this sample's duty and voltage held.
            const double dt = std::clamp(ss[k + 1].t - s.t, 0.0, 0.05);
            const int n = std::max(1, static_cast<int>(std::ceil(dt / kMaxSub)));
            for (int j = 0; j < n; ++j) {
                for (int m = 0; m < kMotorCount; ++m) {
                    const auto mi = static_cast<std::size_t>(m);
                    const double load = propForces(p.prop, motors[mi].omega(), 0.0, kRho).torque_nm;
                    motors[mi].step(s.duty[mi], s.vbat, load, dt / n);
                }
            }
        }
    }
    if (c.samples > 0) {
        c.rpm_rms = std::sqrt(rpm_sq / static_cast<double>(rpm_n));
        c.rpm_bias = rpm_sum / static_cast<double>(rpm_n);
        c.current_rms = std::sqrt(i_sq / static_cast<double>(c.samples));
        c.current_bias = i_sum / static_cast<double>(c.samples);
    }
    return c;
}

double initialSoc(const BatteryParams& battery, const LogSample& first, double current_scale) {
    const double i0 = current_scale * first.current;
    double v_cell = first.vbat / battery.cells;
    double soc = socForCellVoltage(battery.chemistry, v_cell);
    for (int it = 0; it < 5; ++it) {  // add back the sag the first frame already shows
        const Battery b(battery, soc);
        const double sag = b.openCircuitVoltage() - b.terminalVoltage(i0);
        v_cell = (first.vbat + sag) / battery.cells;
        soc = socForCellVoltage(battery.chemistry, v_cell);
    }
    return soc;
}

BatteryCheck checkBattery(const DroneParams& p, const std::vector<FlightLog>& logs, double current_scale) {
    BatteryCheck c;
    double sq = 0.0;
    double sum = 0.0;
    for (const FlightLog& log : logs) {
        const auto& ss = log.samples;
        if (ss.size() < 2) {
            continue;
        }
        BatteryParams bp = p.battery;
        bp.start_temp_c = kReplayPackTempC;
        bp.ambient_c = kReplayTempC;
        Battery b(bp, initialSoc(bp, ss[0], current_scale));
        for (std::size_t k = 0; k + 1 < ss.size(); ++k) {
            const double amps = std::max(current_scale * ss[k].current, 0.0);
            if (isFlying(ss[k])) {
                const double e = b.terminalVoltage(amps) - ss[k].vbat;
                sq += e * e;
                sum += e;
                ++c.samples;
            }
            b.step(amps, std::clamp(ss[k + 1].t - ss[k].t, 0.0, 0.05));
        }
    }
    if (c.samples > 0) {
        c.v_rms = std::sqrt(sq / static_cast<double>(c.samples));
        c.v_bias = sum / static_cast<double>(c.samples);
    }
    return c;
}

AttitudeFit fitInertia(const DroneParams& p, const std::vector<FlightLog>& logs, double cutoff_hz) {
    AttitudeFit fit;
    // Sums for the regression of acceleration on torque, per axis, with an intercept.
    std::array<double, 3> st{}, sa{}, stt{}, saa{}, sta{};
    long n = 0;
    const double j_rotor = p.motor.rotor_inertia + p.prop.inertia;
    for (const FlightLog& log : logs) {
        // Work on runs of consecutive flying frames.
        const auto& ss = log.samples;
        std::size_t a = 0;
        while (a < ss.size()) {
            while (a < ss.size() && !isFlying(ss[a])) {
                ++a;
            }
            std::size_t b = a;
            while (b < ss.size() && isFlying(ss[b])) {
                ++b;
            }
            if (b - a < 200) {
                a = b;
                continue;
            }
            const std::size_t len = b - a;
            std::vector<double> t(len);
            std::array<std::vector<double>, 3> rate, torque;
            std::array<std::vector<double>, kMotorCount> w;
            for (auto& v : rate) v.resize(len);
            for (auto& v : torque) v.resize(len);
            for (auto& v : w) v.resize(len);
            for (std::size_t k = 0; k < len; ++k) {
                const LogSample& s = ss[a + k];
                t[k] = s.t;
                const double d2r = kPi / 180.0;
                // Betaflight's gyro axes are forward-left-up; the model is FRD.
                rate[0][k] = s.gyro_dps.x * d2r;
                rate[1][k] = -s.gyro_dps.y * d2r;
                rate[2][k] = -s.gyro_dps.z * d2r;
                Vec3 tau;
                for (int m = 0; m < kMotorCount; ++m) {
                    const auto mi = static_cast<std::size_t>(m);
                    const RotorLayout& r = p.rotors[mi];
                    const double om = rpmToRadS(s.rpm[mi]);
                    w[mi][k] = om;
                    const PropForces pf = propForces(p.prop, om, 0.0, kRho);
                    tau += r.position_body.cross(Vec3{0.0, 0.0, -pf.thrust_n});
                    tau += Vec3{0.0, 0.0, -static_cast<double>(r.spin) * pf.torque_nm};
                }
                torque[0][k] = tau.x;
                torque[1][k] = tau.y;
                torque[2][k] = tau.z;
            }
            // Same zero-phase low-pass on everything, then differentiate.
            for (int ax = 0; ax < 3; ++ax) {
                rate[static_cast<std::size_t>(ax)] = zeroPhase(rate[static_cast<std::size_t>(ax)], t, cutoff_hz);
                torque[static_cast<std::size_t>(ax)] = zeroPhase(torque[static_cast<std::size_t>(ax)], t, cutoff_hz);
            }
            for (auto& v : w) {
                v = zeroPhase(v, t, cutoff_hz);
            }
            for (std::size_t k = 1; k + 1 < len; ++k) {
                const double dt = t[k + 1] - t[k - 1];
                if (dt <= 0.0 || dt > 0.02) {
                    continue;
                }
                std::array<double, 3> tau{torque[0][k], torque[1][k], torque[2][k]};
                // Spinning a rotor up pushes the frame the other way (yaw).
                for (int m = 0; m < kMotorCount; ++m) {
                    const auto mi = static_cast<std::size_t>(m);
                    const double dw = (w[mi][k + 1] - w[mi][k - 1]) / dt;
                    tau[2] += -static_cast<double>(p.rotors[mi].spin) * j_rotor * dw;
                }
                for (std::size_t ax = 0; ax < 3; ++ax) {
                    const double acc = (rate[ax][k + 1] - rate[ax][k - 1]) / dt;
                    st[ax] += tau[ax];
                    sa[ax] += acc;
                    stt[ax] += tau[ax] * tau[ax];
                    saa[ax] += acc * acc;
                    sta[ax] += tau[ax] * acc;
                }
                ++n;
            }
            a = b;
        }
    }
    fit.samples = n;
    if (n < 10) {
        return fit;
    }
    const double nn = static_cast<double>(n);
    std::array<double, 3> inertia{}, r2{};
    for (std::size_t ax = 0; ax < 3; ++ax) {
        const double vt = stt[ax] / nn - (st[ax] / nn) * (st[ax] / nn);
        const double va = saa[ax] / nn - (sa[ax] / nn) * (sa[ax] / nn);
        const double cov = sta[ax] / nn - (st[ax] / nn) * (sa[ax] / nn);
        // acc = tau / I: regress acceleration on torque (torque is the cleaner signal).
        inertia[ax] = cov != 0.0 ? vt / cov : 0.0;
        r2[ax] = vt > 0.0 && va > 0.0 ? cov * cov / (vt * va) : 0.0;
    }
    fit.inertia = {inertia[0], inertia[1], inertia[2]};
    fit.r2 = {r2[0], r2[1], r2[2]};
    return fit;
}

std::vector<double> nelderMead(const std::function<double(const std::vector<double>&)>& f, std::vector<double> x0,
                               const std::vector<double>& step, int max_evals, double tol) {
    const std::size_t n = x0.size();
    std::vector<std::vector<double>> pts(n + 1, x0);
    std::vector<double> val(n + 1);
    for (std::size_t i = 0; i < n; ++i) {
        pts[i + 1][i] += step[i];
    }
    int evals = 0;
    for (std::size_t i = 0; i <= n; ++i) {
        val[i] = f(pts[i]);
        ++evals;
    }
    while (evals < max_evals) {
        std::vector<std::size_t> order(n + 1);
        std::iota(order.begin(), order.end(), 0);
        std::sort(order.begin(), order.end(), [&](std::size_t a, std::size_t b) { return val[a] < val[b]; });
        const std::size_t best = order[0];
        const std::size_t worst = order[n];
        const std::size_t second = order[n - 1];
        if (std::fabs(val[worst] - val[best]) <= tol * (std::fabs(val[best]) + 1e-12)) {
            break;
        }
        std::vector<double> c(n, 0.0);
        for (std::size_t i = 0; i <= n; ++i) {
            if (i == worst) continue;
            for (std::size_t d = 0; d < n; ++d) c[d] += pts[i][d] / static_cast<double>(n);
        }
        auto along = [&](double k) {
            std::vector<double> x(n);
            for (std::size_t d = 0; d < n; ++d) x[d] = c[d] + k * (pts[worst][d] - c[d]);
            return x;
        };
        const std::vector<double> xr = along(-1.0);
        const double fr = f(xr);
        ++evals;
        if (fr < val[best]) {
            const std::vector<double> xe = along(-2.0);
            const double fe = f(xe);
            ++evals;
            if (fe < fr) {
                pts[worst] = xe;
                val[worst] = fe;
            } else {
                pts[worst] = xr;
                val[worst] = fr;
            }
        } else if (fr < val[second]) {
            pts[worst] = xr;
            val[worst] = fr;
        } else {
            const std::vector<double> xc = along(fr < val[worst] ? -0.5 : 0.5);
            const double fc = f(xc);
            ++evals;
            if (fc < std::min(fr, val[worst])) {
                pts[worst] = xc;
                val[worst] = fc;
            } else {
                for (std::size_t i = 0; i <= n; ++i) {
                    if (i == best) continue;
                    for (std::size_t d = 0; d < n; ++d) pts[i][d] = pts[best][d] + 0.5 * (pts[i][d] - pts[best][d]);
                    val[i] = f(pts[i]);
                    ++evals;
                }
            }
        }
    }
    const auto it = std::min_element(val.begin(), val.end());
    return pts[static_cast<std::size_t>(it - val.begin())];
}

}  // namespace fpv
