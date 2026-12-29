#include <catch2/catch_approx.hpp>
#include <catch2/catch_test_macros.hpp>

#include <cmath>

#include "fpv/flight_replay.hpp"
#include "fpv/presets.hpp"

using namespace fpv;
using Catch::Approx;

namespace {

/// The model's own flight as a log: held at a slight nose-down tilt with a throttle step.
FlightLog ownFlight(const DroneParams& p, const Atmosphere& air) {
    Drone d(p, 0.8);
    d.environment().floor_z = 1e6;
    d.setAtmosphere(air);
    const Quat tilt = Quat::fromEuler(0.0, -0.3, 0.0);
    RigidState s;
    s.attitude = tilt;
    d.reset(s, 0.8);
    FlightLog log;
    log.name = "own";
    log.has_attitude = true;
    constexpr double kDt = 1.0 / 8000.0;
    for (int i = 0; i < 8 * 8000; ++i) {
        const double t = i * kDt;
        const double duty = t < 4.0 ? 0.47 : 0.62;
        d.mutableState().attitude = tilt;
        d.mutableState().rates = {};
        if (t < 0.5) {
            d.mutableState().velocity = {};
        }
        d.step({duty, duty, duty, duty}, kDt);
        if (i % 8 == 0) {
            const SensorReadings& r = d.sensors();
            LogSample x;
            x.t = t;
            x.armed = true;
            x.throttle_us = 1500.0;
            x.acc_g = {r.accel.x / kGravity, -r.accel.y / kGravity, -r.accel.z / kGravity};
            x.attitude = tilt;
            x.vbat = r.battery_v;
            x.current = r.battery_a;
            x.baro_m = -d.state().position.z;
            x.duty.fill(duty);
            for (std::size_t m = 0; m < kMotorCount; ++m) {
                x.rpm[m] = radSToRpm(d.motor(static_cast<int>(m)).omega());
            }
            log.samples.push_back(x);
        }
    }
    return log;
}

DroneParams quiet() {
    DroneParams p = pavo20ProII4SIdeal();
    p.aero.vrs_thrust_noise = 0.0;
    p.aero.wake_particles = false;
    p.sensors.enabled = false;
    return p;
}

}  // namespace

TEST_CASE("flight replay finds the model's own flight again", "[replay]") {
    const DroneParams p = quiet();
    Atmosphere air;
    air.temperature_c = 4.0;
    air.elevation_m = 1350.0;
    const FlightLog log = ownFlight(p, air);
    const FlightCheck a = checkFlight(replayFlight(p, log, air, false));
    CHECK(a.seconds > 5.0);
    CHECK(a.acc_rms_z < 0.02);
    CHECK(a.acc_rms_xy < 0.02);
    CHECK(a.climb_rms < 0.3);
    const FlightCheck m = checkFlight(replayFlight(p, log, air, true));
    CHECK(m.rpm_rms < 0.02);
    CHECK(m.current_rms < 0.4);

    // Too much thrust shows as a climb the log does not have.
    DroneParams strong = p;
    strong.prop.ct_scale *= 1.1;
    CHECK(checkFlight(replayFlight(strong, log, air, false)).climb_bias > 0.3);
}

TEST_CASE("nose-up moment levels off with speed and is weaker sideways", "[aero]") {
    DroneParams p = quiet();
    REQUIRE(p.aero.lip_moment_speed_ms > 0.0);
    // Rotation picked up in 10 ms after being held at speed.
    auto kick = [&](const Vec3& v) {
        Drone d(p, 0.8);
        d.environment().floor_z = 1e6;
        constexpr double kDt = 1.0 / 8000.0;
        for (int i = 0; i < 4080; ++i) {
            if (i < 4000) {
                d.mutableState().attitude = {};
                d.mutableState().rates = {};
            }
            d.mutableState().velocity = v;
            d.step({0.45, 0.45, 0.45, 0.45}, kDt);
        }
        return d.state().rates;
    };
    const double p4 = kick({4.0, 0.0, 0.0}).y;
    const double p12 = kick({12.0, 0.0, 0.0}).y;
    CHECK(p4 > 0.0);
    CHECK(p12 > p4);
    CHECK(p12 < 2.5 * p4);  // three times the speed, well under three times the moment
    CHECK(std::fabs(kick({0.0, 4.0, 0.0}).x) < 0.6 * p4 * p.inertia_diag.y / p.inertia_diag.x);
}
