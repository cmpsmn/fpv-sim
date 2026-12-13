#include <catch2/catch_test_macros.hpp>
#include <catch2/catch_approx.hpp>

#include <cmath>
#include <cstdio>
#include <fstream>

#include "fpv/powertrain.hpp"
#include "fpv/presets.hpp"
#include "fpv/replay.hpp"

using namespace fpv;
using Catch::Approx;

namespace {

/// A synthetic "log": the model's own motors at a steady duty, as a blackbox would
/// record them.
FlightLog synthetic(const DroneParams& p, double duty, double seconds) {
    FlightLog log;
    log.name = "synthetic";
    std::array<MotorEsc, kMotorCount> m{MotorEsc(p.motor, p.esc, p.prop), MotorEsc(p.motor, p.esc, p.prop),
                                        MotorEsc(p.motor, p.esc, p.prop), MotorEsc(p.motor, p.esc, p.prop)};
    const double v = 15.5;
    const double dt = 0.001;
    double thrust = 0.0;
    for (int k = 0; k < static_cast<int>(seconds / dt); ++k) {
        LogSample s;
        s.t = k * dt;
        s.armed = true;
        s.throttle_us = 1500.0;
        s.vbat = v;
        double bus = p.avionics_current_a;
        thrust = 0.0;
        for (std::size_t i = 0; i < m.size(); ++i) {
            s.duty[i] = duty;
            s.rpm[i] = radSToRpm(m[i].omega());
            bus += m[i].busCurrent();
            thrust += propForces(p.prop, m[i].omega(), 0.0, airDensity(21.0, 0.0)).thrust_n;
            for (int j = 0; j < 8; ++j) {
                m[i].step(duty, v, propForces(p.prop, m[i].omega(), 0.0, airDensity(21.0, 0.0)).torque_nm, dt / 8);
            }
        }
        s.current = bus;
        s.acc_g = {0.0, 0.0, thrust / (p.totalMass() * kGravity)};
        log.samples.push_back(s);
    }
    return log;
}

}  // namespace

TEST_CASE("replay of the model's own log matches it", "[replay]") {
    const DroneParams p = pavo20ProII4SIdeal();
    const FlightLog log = synthetic(p, 0.45, 3.0);
    const ThrustCheck t = checkThrust(p, {log});
    CHECK(t.model_over_measured == Approx(1.0).epsilon(1e-6));
    const PowertrainCheck c = checkPowertrain(p, {log});
    CHECK(c.samples > 100);
    CHECK(std::fabs(c.rpm_bias) < 0.01);
    CHECK(std::fabs(c.current_bias) < 0.02);

    // A model with more prop power spins slower and draws more on the same log.
    DroneParams heavy = p;
    heavy.prop.cp_scale *= 1.3;
    const PowertrainCheck h = checkPowertrain(heavy, {log});
    CHECK(h.rpm_bias < -0.03);
}

TEST_CASE("fitting recovers the prop power scale from a log", "[replay]") {
    const DroneParams truth = pavo20ProII4SIdeal();
    const FlightLog log = decimate(synthetic(truth, 0.45, 3.0), 10);
    DroneParams guess = truth;
    auto cost = [&](const std::vector<double>& x) {
        guess.prop.cp_scale = x[0];
        const PowertrainCheck c = checkPowertrain(guess, {log});
        return c.rpm_rms * c.rpm_rms + c.current_rms * c.current_rms;
    };
    const std::vector<double> x = nelderMead(cost, {truth.prop.cp_scale * 1.4}, {0.2}, 200, 1e-10);
    CHECK(x[0] == Approx(truth.prop.cp_scale).epsilon(0.03));
}

TEST_CASE("Nelder-Mead finds a quadratic's minimum", "[replay]") {
    auto f = [](const std::vector<double>& x) {
        return (x[0] - 1.0) * (x[0] - 1.0) + 3.0 * (x[1] + 2.0) * (x[1] + 2.0);
    };
    const std::vector<double> x = nelderMead(f, {0.0, 0.0}, {0.5, 0.5}, 500, 1e-12);
    CHECK(x[0] == Approx(1.0).margin(1e-3));
    CHECK(x[1] == Approx(-2.0).margin(1e-3));
}

TEST_CASE("log CSV loads the decoder's columns", "[replay]") {
    const char* path = "test_replay_log.csv";
    {
        std::ofstream f(path);
        f << "t_s,armed,throttle_us,setpoint_r,setpoint_p,setpoint_y,gyro_r,gyro_p,gyro_y,acc_x,acc_y,acc_z,"
             "duty0,duty1,duty2,duty3,rpm0,rpm1,rpm2,rpm3,vbat_v,current_a\n";
        f << "0.001,1,1500,0,0,0,1.0,-2.0,3.0,0.01,0.02,1.05,0.41,0.42,0.43,0.44,25000,25100,25200,25300,15.80,4.20\n";
    }
    FlightLog log;
    std::string error;
    REQUIRE(loadLogCsv(path, log, error));
    REQUIRE(log.samples.size() == 1);
    const LogSample& s = log.samples[0];
    CHECK(s.armed);
    CHECK(s.duty[3] == Approx(0.44));
    CHECK(s.rpm[1] == Approx(25100.0));
    CHECK(s.gyro_dps.z == Approx(3.0));
    CHECK(s.acc_g.z == Approx(1.05));
    CHECK(s.vbat == Approx(15.8));
    CHECK(isFlying(s));
    std::remove(path);
}
