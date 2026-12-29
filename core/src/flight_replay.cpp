#include "fpv/flight_replay.hpp"

#include <algorithm>
#include <cmath>

namespace fpv {

namespace {

/// Zero-phase first-order low-pass (forward and back) over a uniformly sampled signal.
template <typename Get, typename Set>
void smooth(std::size_t n, double dt, double hz, Get get, Set set) {
    if (n == 0) {
        return;
    }
    const double a = dt / (1.0 / (2.0 * kPi * hz) + dt);
    std::vector<double> y(n);
    double s = get(0);
    for (std::size_t i = 0; i < n; ++i) {
        s += a * (get(i) - s);
        y[i] = s;
    }
    for (std::size_t i = n; i-- > 0;) {
        s += a * (y[i] - s);
        set(i, s);
    }
}

}  // namespace

std::vector<FlightFrame> replayFlight(const DroneParams& params, const FlightLog& log, const Atmosphere& air,
                                      bool drive_motors, const Vec3& wind, double dt) {
    std::vector<FlightFrame> out;
    const auto& in = log.samples;
    if (!log.has_attitude || in.size() < 100) {
        return out;
    }
    DroneParams p = params;
    // Expected forces only: no noise, no sensor errors.
    p.aero.vrs_thrust_noise = 0.0;
    p.aero.wake_particles = false;
    p.aero.surface_turbulence = false;
    p.sensors.enabled = false;

    // Resample the log at dt.
    const double t0 = in.front().t;
    const auto n = static_cast<std::size_t>((in.back().t - t0) / dt);
    std::vector<LogSample> s(n);
    std::size_t k = 0;
    for (std::size_t i = 0; i < n; ++i) {
        const double t = t0 + static_cast<double>(i) * dt;
        while (k + 1 < in.size() && in[k + 1].t <= t) {
            ++k;
        }
        // Mean over the step, so the 1 kHz noise does not alias.
        s[i] = in[k];
        std::size_t m = 1;
        for (std::size_t j = k + 1; j < in.size() && in[j].t < t + dt; ++j, ++m) {
            for (std::size_t r = 0; r < kMotorCount; ++r) {
                s[i].duty[r] += in[j].duty[r];
                s[i].rpm[r] += in[j].rpm[r];
            }
            s[i].gyro_dps += in[j].gyro_dps;
            s[i].acc_g += in[j].acc_g;
            s[i].current += in[j].current;
            s[i].vbat += in[j].vbat;
        }
        const double w = 1.0 / static_cast<double>(m);
        for (std::size_t r = 0; r < kMotorCount; ++r) {
            s[i].duty[r] *= w;
            s[i].rpm[r] *= w;
        }
        s[i].gyro_dps = s[i].gyro_dps * w;
        s[i].acc_g = s[i].acc_g * w;
        s[i].current *= w;
        s[i].vbat *= w;
    }
    // Body rates, FRD, without the motor vibration.
    std::vector<Vec3> rates(n);
    const double d2r = kPi / 180.0;
    smooth(n, dt, 40.0, [&](std::size_t i) { return s[i].gyro_dps.x * d2r; }, [&](std::size_t i, double v) { rates[i].x = v; });
    smooth(n, dt, 40.0, [&](std::size_t i) { return -s[i].gyro_dps.y * d2r; }, [&](std::size_t i, double v) { rates[i].y = v; });
    smooth(n, dt, 40.0, [&](std::size_t i) { return -s[i].gyro_dps.z * d2r; }, [&](std::size_t i, double v) { rates[i].z = v; });

    Drone drone(p);
    drone.environment().floor_z = 1e6;
    drone.environment().wind_world = wind;
    drone.setAtmosphere(air);
    drone.reset({}, 1.0);
    drone.setAtmosphere(air);

    // The replay's own motors for drive_motors: four sub-steps per frame, prop load from the
    // drone's airspeed. Per-motor parts as in the drone.
    std::vector<MotorEsc> motors;
    for (int i = 0; i < kMotorCount; ++i) {
        MotorParams m = p.motor;
        m.kv_rpm_per_v *= p.rotor_variation[static_cast<std::size_t>(i)].kv_scale;
        m.resistance_ohm *= p.rotor_variation[static_cast<std::size_t>(i)].resistance_scale;
        motors.emplace_back(m, p.esc, p.prop);
        motors.back().setAmbient(air.temperature_c);
    }
    const double rho = airDensity(air.temperature_c, air.elevation_m);
    const double j_rotor = p.motor.rotor_inertia + p.prop.inertia;

    out.resize(n);
    bool was_flying = false;
    double fly_since = 0.0;
    double unusual_until = -1.0;
    for (std::size_t i = 0; i < n; ++i) {
        const LogSample& x = s[i];
        FlightFrame& f = out[i];
        f.t = x.t;
        // Take-off: throttle up. From then on the quad counts as flying until it disarms.
        const bool airborne = x.armed && (was_flying || isFlying(x));
        RigidState& st = drone.mutableState();
        if (!airborne) {
            st.velocity = {};
            fly_since = x.t;
        }
        if (x.acc_g.norm() > 7.0) {
            unusual_until = x.t + 1.0;  // a bump: the airspeed is anyone's guess
        }
        was_flying = airborne;
        st.attitude = x.attitude;
        st.rates = rates[i];

        double rpm_model = 0.0;
        double amps = p.avionics_current_a;
        for (int r = 0; r < kMotorCount; ++r) {
            const auto ri = static_cast<std::size_t>(r);
            const double w_log = rpmToRadS(x.rpm[ri]);
            const RotorVariation& var = p.rotor_variation[ri];
            const double edge_axial = st.attitude.rotateInv(st.velocity - wind).dot({0.0, 0.0, -1.0});
            const Vec3 vb = st.attitude.rotateInv(st.velocity - wind);
            MotorEsc& m = motors[ri];
            auto load = [&](double w) {
                double q = propForces(p.prop, w, edge_axial, rho).torque_nm * var.cp_scale;
                const EdgewiseResult ew = edgewiseFlow(p.prop, p.aero.ducted, w, edge_axial, std::hypot(vb.x, vb.y));
                q *= 1.0 + p.aero.translational_lift_share * (ew.torque_ratio - 1.0);
                return q;
            };
            double w = w_log;
            double shaft = 0.0;
            if (drive_motors) {
                if (!airborne) {
                    m.setOmega(w_log);
                }
                const double q = load(m.omega());
                double bus = 0.0;
                constexpr int kSub = 4;
                for (int j = 0; j < kSub; ++j) {
                    m.step(x.duty[ri], x.vbat, q, dt / kSub);
                    bus += m.busCurrent() / kSub;
                }
                w = m.omega();
                shaft = m.shaftTorque();
                amps += bus;
            } else {
                const std::size_t a = i > 0 ? i - 1 : 0;
                const std::size_t b = std::min(i + 1, n - 1);
                const double dw = rpmToRadS(s[b].rpm[ri] - s[a].rpm[ri]) / (static_cast<double>(b - a) * dt);
                shaft = load(w_log) + j_rotor * dw;
            }
            rpm_model += radSToRpm(w) / kMotorCount;
            f.rpm_log += x.rpm[ri] / kMotorCount;
            f.duty += x.duty[ri] / kMotorCount;
            drone.setMotorState(r, w, shaft);
        }
        const Vec3 rates0 = st.rates;
        const Vec3 vb = st.attitude.rotateInv(st.velocity - wind);
        f.airspeed = vb.norm();
        f.v_axial = -vb.z;
        drone.step({0.0, 0.0, 0.0, 0.0}, dt);
        f.acc_model = drone.sensors().accel / kGravity;
        f.acc_log = {x.acc_g.x, -x.acc_g.y, -x.acc_g.z};
        f.ang_acc_model = (drone.state().rates - rates0) / dt;
        f.ang_acc_log = (rates[std::min(i + 1, n - 1)] - rates[i > 0 ? i - 1 : 0]) / (2.0 * dt);
        f.alt_model = -drone.state().position.z;
        f.alt_log = x.baro_m;
        f.rpm_model = rpm_model;
        f.current_model = amps;
        f.current_log = x.current;
        f.use = airborne && x.t - fly_since > 1.0 && x.t > unusual_until;
    }
    return out;
}

FlightCheck checkFlight(const std::vector<FlightFrame>& f, double current_scale, double baro_speed_error) {
    FlightCheck c;
    const std::size_t n = f.size();
    if (n < 10) {
        return c;
    }
    const double dt = f[1].t - f[0].t;
    std::array<std::vector<double>, 9> v;
    for (auto& x : v) {
        x.resize(n);
    }
    smooth(n, dt, 4.0, [&](std::size_t i) { return f[i].acc_model.x - f[i].acc_log.x; }, [&](std::size_t i, double y) { v[0][i] = y; });
    smooth(n, dt, 4.0, [&](std::size_t i) { return f[i].acc_model.y - f[i].acc_log.y; }, [&](std::size_t i, double y) { v[1][i] = y; });
    smooth(n, dt, 4.0, [&](std::size_t i) { return f[i].acc_model.z - f[i].acc_log.z; }, [&](std::size_t i, double y) { v[2][i] = y; });
    smooth(n, dt, 10.0, [&](std::size_t i) { return f[i].rpm_model - f[i].rpm_log; }, [&](std::size_t i, double y) { v[3][i] = y; });
    smooth(n, dt, 10.0, [&](std::size_t i) { return f[i].rpm_log; }, [&](std::size_t i, double y) { v[4][i] = y; });
    smooth(n, dt, 10.0, [&](std::size_t i) { return f[i].current_model - current_scale * f[i].current_log; },
           [&](std::size_t i, double y) { v[5][i] = y; });
    smooth(n, dt, 2.0, [&](std::size_t i) { return f[i].alt_log - baro_speed_error * f[i].airspeed * f[i].airspeed; }, [&](std::size_t i, double y) { v[6][i] = y; });
    smooth(n, dt, 2.0, [&](std::size_t i) { return f[i].ang_acc_model.x - f[i].ang_acc_log.x; }, [&](std::size_t i, double y) { v[7][i] = y; });
    smooth(n, dt, 2.0, [&](std::size_t i) { return f[i].ang_acc_model.y - f[i].ang_acc_log.y; }, [&](std::size_t i, double y) { v[8][i] = y; });
    const auto win = static_cast<std::size_t>(kClimbWindow / dt);
    double nz = 0.0, nn = 0.0, nc = 0.0;
    std::vector<char> clean(n, 0);  // accelerometer usable: no high rpm within 0.15 s
    const auto guard = static_cast<std::size_t>(0.15 / dt);
    std::size_t last_hot = 0;
    bool hot_seen = false;
    for (std::size_t i = 0; i < n; ++i) {
        if (v[4][i] > kAccMaxRpm) {
            for (std::size_t j = i > guard ? i - guard : 0; j <= i; ++j) clean[j] = 0;
            last_hot = i;
            hot_seen = true;
        }
        clean[i] = !(hot_seen && i - last_hot < guard);
    }
    for (std::size_t i = 0; i < n; ++i) {
        if (!f[i].use) {
            continue;
        }
        nn += 1.0;
        if (clean[i]) {
            nz += 1.0;
            c.acc_rms_xy += 0.5 * (v[0][i] * v[0][i] + v[1][i] * v[1][i]);
            c.acc_rms_z += v[2][i] * v[2][i];
            c.acc_bias_z -= v[2][i];  // > 0: the model pushes up more than the log
        }
        c.balance_rms += 0.5 * (v[7][i] * v[7][i] + v[8][i] * v[8][i]);
        const double w = std::max(v[4][i], 8000.0);
        c.rpm_rms += v[3][i] * v[3][i] / (w * w);
        c.rpm_bias += v[3][i] / w;
        c.current_rms += v[5][i] * v[5][i];
        c.current_bias += v[5][i];
        if (i + win < n && f[i + win].use) {
            const double e = (f[i + win].alt_model - f[i].alt_model) - (v[6][i + win] - v[6][i]);
            nc += 1.0;
            c.climb_rms += e * e;
            c.climb_bias += e;
        }
    }
    nz = std::max(nz, 1.0);
    nc = std::max(nc, 1.0);
    c.seconds = nn * dt;
    nn = std::max(nn, 1.0);
    c.acc_rms_xy = std::sqrt(c.acc_rms_xy / nz);
    c.acc_rms_z = std::sqrt(c.acc_rms_z / nz);
    c.acc_bias_z /= nz;
    c.climb_rms = std::sqrt(c.climb_rms / nc);
    c.climb_bias /= nc;
    c.rpm_rms = std::sqrt(c.rpm_rms / nn);
    c.rpm_bias /= nn;
    c.current_rms = std::sqrt(c.current_rms / nn);
    c.current_bias /= nn;
    c.balance_rms = std::sqrt(c.balance_rms / nn);
    return c;
}

FlightCheck combine(const std::vector<FlightCheck>& parts) {
    FlightCheck c;
    double total = 0.0;
    for (const FlightCheck& x : parts) {
        total += x.seconds;
    }
    if (total <= 0.0) {
        return c;
    }
    for (auto m : {&FlightCheck::acc_rms_xy, &FlightCheck::acc_rms_z, &FlightCheck::climb_rms, &FlightCheck::rpm_rms,
                   &FlightCheck::current_rms, &FlightCheck::balance_rms}) {
        for (const FlightCheck& x : parts) {
            c.*m += x.seconds * x.*m * x.*m;
        }
        c.*m = std::sqrt(c.*m / total);
    }
    for (auto m : {&FlightCheck::acc_bias_z, &FlightCheck::climb_bias, &FlightCheck::rpm_bias, &FlightCheck::current_bias}) {
        for (const FlightCheck& x : parts) {
            c.*m += x.seconds * x.*m;
        }
        c.*m /= total;
    }
    c.seconds = total;
    return c;
}

}  // namespace fpv
