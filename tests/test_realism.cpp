// Tests for the realism audit's additions (2026-12-13): surfaces from the map, multirotor
// ground effect, turbulence near surfaces, room air and outdoor turbulence, wake puffs,
// Reynolds-number prop data, motor and battery heat, ESC delays, build spread, sensor
// errors and prop damage.

#include <catch2/catch_approx.hpp>
#include <catch2/catch_test_macros.hpp>

#include <cmath>
#include <memory>

#include "fpv/aero.hpp"
#include "fpv/analysis.hpp"
#include "fpv/collision.hpp"
#include "fpv/drone.hpp"
#include "fpv/drone_spec.hpp"
#include "fpv/presets.hpp"

using Catch::Approx;
using namespace fpv;

namespace {

constexpr double kDt = 1.0 / 8000.0;

/// Steps the drone `n` times with the same command, holding its pose (a test stand).
void hold(Drone& d, const RigidState& pose, double cmd, int n) {
    for (int i = 0; i < n; ++i) {
        d.mutableState() = pose;
        d.step({cmd, cmd, cmd, cmd}, kDt);
    }
}

double hoverCmd(const DroneParams& p) { return deriveStats(p).hover_throttle; }

std::shared_ptr<const CollisionWorld> floorAndTable() {
    CollisionBox floor;
    floor.center = {0.0, 0.0, 0.5};  // top at z = 0
    floor.half = {10.0, 10.0, 0.5};
    CollisionBox table;
    table.center = {0.0, 0.0, -0.375};  // top 0.75 m above the floor, x from -0.5 to 0.5
    table.half = {0.5, 0.5, 0.375};
    return std::make_shared<CollisionWorld>(std::vector<CollisionBox>{floor, table});
}

}  // namespace

TEST_CASE("multirotor ground effect is stronger and reaches further than one rotor's", "[aero][realism]") {
    AeroParams single;
    AeroParams multi;
    const double r = 0.028;
    multi.rotor_spacing_side_m = 0.066;
    multi.rotor_spacing_diag_m = 0.094;
    multi.ground_effect_kb = 2.0;
    for (double h : {1.0, 2.0, 4.0}) {
        CHECK(groundEffectGain(multi, r, h * r) > groundEffectGain(single, r, h * r));
    }
    // About +11 % at two radii for a Pavo20-size frame (Sanchez-Cuevas et al. 2017).
    CHECK(groundEffectGain(multi, r, 2.0 * r) == Approx(1.11).margin(0.02));
    CHECK(groundEffectGain(single, r, 2.0 * r) == Approx(1.016).margin(0.005));
}

TEST_CASE("furniture from the map gives a ground cushion, and only under the rotors over it", "[aero][realism]") {
    const DroneParams p = pavo20ProII4SIdeal();
    const double cmd = hoverCmd(p);
    auto gains = [&](const Vec3& pos) {
        Drone d(p, 0.8);
        RigidState s;
        s.position = pos;
        d.reset(s, 0.8);
        d.environment().world = floorAndTable();
        hold(d, s, cmd, 400);
        return std::array<double, 4>{d.surfaceGain(0), d.surfaceGain(1), d.surfaceGain(2), d.surfaceGain(3)};
    };
    // 3 cm above the table top (rotors a few mm higher), and the same height away from it.
    const auto over = gains({0.0, 0.0, -0.78});
    const auto away = gains({3.0, 0.0, -0.78});
    for (int i = 0; i < 4; ++i) {
        CHECK(over[static_cast<std::size_t>(i)] > 1.08);
        CHECK(away[static_cast<std::size_t>(i)] < 1.001);
    }
    // Centred on the table's front edge (x = 0.5): rear motors (1, 3) over the table, front
    // motors (2, 4) over the 0.75 m drop.
    const auto edge = gains({0.5, 0.0, -0.78});
    CHECK(edge[0] > 1.08);
    CHECK(edge[2] > 1.08);
    CHECK(edge[1] < 1.01);
    CHECK(edge[3] < 1.01);
}

TEST_CASE("flying close to a wall shakes the quad more than open air", "[aero][realism]") {
    DroneParams p = pavo20ProII4SIdeal();
    p.sensors.enabled = false;  // read the true specific force
    const double cmd = hoverCmd(p);
    auto shake = [&](double wall_gap) {
        Drone d(p, 0.8);
        RigidState s;
        s.position = {0.0, 0.0, -1.5};
        d.reset(s, 0.8);
        d.environment().surfaces = {AeroPlane{{0.0, wall_gap, 0.0}, {0.0, -1.0, 0.0}, 1.0}};
        double sum2 = 0.0;
        int n = 0;
        for (int i = 0; i < 6000; ++i) {
            d.mutableState().position = s.position;
            d.mutableState().velocity = {};
            d.mutableState().attitude = {};
            d.mutableState().rates = {};
            d.step({cmd, cmd, cmd, cmd}, kDt);
            if (i > 2000) {
                const Vec3 a = d.sensors().accel;
                sum2 += a.x * a.x + a.y * a.y;
                ++n;
            }
        }
        return std::sqrt(sum2 / n);
    };
    // Rotor plane about 3 cm (about one radius) from the wall vs. far from it.
    CHECK(shake(0.033 + 0.03) > 1.3 * shake(5.0));
}

TEST_CASE("air density follows temperature and elevation", "[environment][realism]") {
    CHECK(airDensity(15.0, 0.0) == Approx(1.225).epsilon(0.002));
    CHECK(airDensity(20.0, 0.0) == Approx(1.204).epsilon(0.002));
    CHECK(airDensity(25.0, 500.0) < 1.14);
    Drone d(pavo20ProII4SIdeal());
    Atmosphere a;
    a.temperature_c = 30.0;
    a.elevation_m = 1000.0;
    d.setAtmosphere(a);
    CHECK(d.environment().air_density == Approx(airDensity(30.0, 1000.0)));
}

TEST_CASE("room air stirs up the longer the quad flies; outdoors only with turbulence", "[environment][realism]") {
    const DroneParams p = pavo20ProII4SIdeal();
    const double cmd = hoverCmd(p);
    auto gust_after = [&](const Atmosphere& a, int steps) {
        Drone d(p, 0.8);
        RigidState s;
        s.position = {0.0, 0.0, -1.5};
        d.reset(s, 0.8);
        d.setAtmosphere(a);
        double sum2 = 0.0;
        int n = 0;
        for (int i = 0; i < steps; ++i) {
            d.mutableState() = s;
            d.step({cmd, cmd, cmd, cmd}, kDt);
            if (i > steps - 8000) {
                sum2 += d.gust().norm2();
                ++n;
            }
        }
        return std::sqrt(sum2 / n);
    };
    Atmosphere room;
    room.room_volume_m3 = 40.0;
    const double early = gust_after(room, 8000);
    const double later = gust_after(room, 8000 * 15);
    CHECK(later > 1.5 * early);
    CHECK(later > 0.05);
    CHECK(later < 1.0);
    Atmosphere calm;
    CHECK(gust_after(calm, 8000) == 0.0);
    Atmosphere gusty;
    gusty.turbulence_ms = 1.5;
    CHECK(gust_after(gusty, 8000 * 5) > 0.5);
}

TEST_CASE("falling back through its own wake costs thrust", "[aero][realism]") {
    DroneParams p = pavo20ProII4SIdeal();
    p.aero.vortex_ring = false;  // isolate the wake puffs from the rotor's own wake model
    const double cmd = hoverCmd(p);
    auto run = [&](bool puffs) {
        DroneParams q = p;
        q.aero.wake_particles = puffs;
        Drone d(q, 0.8);
        RigidState s;
        s.position = {0.0, 0.0, -10.0};
        d.reset(s, 0.8);
        hold(d, s, cmd, 800);
        // Punch up 2.4 m at 6 m/s, leaving downwash along the path, then fall back through it.
        RigidState t = s;
        double thrust = 0.0;
        double thrust2 = 0.0;
        int n = 0;
        for (int i = 0; i < 6400; ++i) {
            const bool up = i < 3200;
            t.velocity = {0.0, 0.0, up ? -6.0 : 6.0};
            t.position.z += t.velocity.z * kDt;
            d.mutableState() = t;
            d.step({cmd, cmd, cmd, cmd}, kDt);
            if (!up && i > 4000) {
                thrust += d.totalThrust();
                thrust2 += d.totalThrust() * d.totalThrust();
                ++n;
            }
        }
        const double mean = thrust / n;
        return std::array<double, 2>{mean, std::sqrt(std::max(thrust2 / n - mean * mean, 0.0))};
    };
    const auto wake = run(true);
    const auto clean = run(false);
    CHECK(wake[0] < 0.99 * clean[0]);  // the air it falls into is already moving down
    CHECK(wake[1] > 3.0 * clean[1]);   // and it is turbulent
}

TEST_CASE("small props lose thrust and need relatively more torque at low rpm", "[prop][realism]") {
    const DroneParams p = pavo20ProII4SIdeal();
    double ct_lo = 0.0, cp_lo = 0.0, ct_hi = 0.0, cp_hi = 0.0;
    p.prop.table.reynoldsFactors(100.0, ct_lo, cp_lo);
    p.prop.table.reynoldsFactors(800.0, ct_hi, cp_hi);
    CHECK(cp_lo > cp_hi);
    CHECK(ct_lo / cp_lo < ct_hi / cp_hi);  // less efficient when slow
    double ct_ref = 0.0, cp_ref = 0.0;
    p.prop.table.reynoldsFactors(p.prop.table.ref_speed, ct_ref, cp_ref);
    CHECK(ct_ref == Approx(1.0).epsilon(1e-6));
    CHECK(cp_ref == Approx(1.0).epsilon(1e-6));
}

TEST_CASE("motors heat up in flight: resistance up, Kv up a little", "[motor][realism]") {
    const DroneParams p = pavo20ProII4SIdeal();
    MotorEsc m(p.motor, p.esc, p.prop);
    m.setAmbient(20.0);
    const double r_cold = m.resistance();
    const double kv_cold = m.kvRad();
    for (int i = 0; i < 8000 * 60; ++i) {
        const double load = propForces(p.prop, m.omega(), 0.0, 1.2).torque_nm;
        m.step(0.45, 15.5, load, kDt);
    }
    CHECK(m.temperature() > 45.0);
    CHECK(m.temperature() < 110.0);
    CHECK(m.resistance() > 1.08 * r_cold);
    CHECK(m.kvRad() > kv_cold);
    // Iron losses grow with speed.
    CHECK(m.noLoadCurrent(rpmToRadS(50000.0)) > m.noLoadCurrent(rpmToRadS(20000.0)));
}

TEST_CASE("a cold pack sags more than a warm one", "[battery][realism]") {
    BatteryParams bp;
    bp.cells = 4;
    bp.r_cell_ohm = 0.02;
    BatteryParams cold = bp;
    cold.start_temp_c = 5.0;
    BatteryParams warm = bp;
    warm.start_temp_c = 40.0;
    const Battery bc(cold);
    const Battery bw(warm);
    CHECK(bc.terminalVoltage(20.0) < bw.terminalVoltage(20.0) - 0.5);
    Battery b(bp);
    for (int i = 0; i < 100 * 120; ++i) {
        b.step(15.0, 0.01);
    }
    CHECK(b.temperature() > bp.start_temp_c + 2.0);
}

TEST_CASE("ESC command and telemetry delays", "[esc][realism]") {
    DroneParams p = pavo20ProII4SIdeal();
    p.esc.command_delay_s = 4 * kDt;
    p.esc.telemetry_delay_s = 2 * kDt;
    Drone d(p, 0.8);
    RigidState s;
    s.position = {0.0, 0.0, -2.0};
    d.reset(s, 0.8);
    for (int i = 0; i < 4; ++i) {
        d.step({0.5, 0.5, 0.5, 0.5}, kDt);
        CHECK(d.motor(0).omega() == 0.0);  // still the delayed zero command
    }
    d.step({0.5, 0.5, 0.5, 0.5}, kDt);
    CHECK(d.motor(0).omega() > 0.0);
    d.step({0.5, 0.5, 0.5, 0.5}, kDt);
    d.step({0.5, 0.5, 0.5, 0.5}, kDt);
    CHECK(d.sensors().motor_rpm[0] > 0.0);
    CHECK(d.sensors().motor_rpm[0] < radSToRpm(d.motor(0).omega()));
}

TEST_CASE("each build has its own spread, repeatable from its seed", "[build][realism]") {
    DroneSpec spec = pavo20ProII4SSpec();
    const DroneParams a = buildDrone(spec);
    const DroneParams b = buildDrone(spec);
    spec.advanced["build_seed"] = {42.0};
    const DroneParams c = buildDrone(spec);
    double mean_ct = 0.0;
    double spread = 0.0;
    for (int i = 0; i < 4; ++i) {
        const auto k = static_cast<std::size_t>(i);
        CHECK(a.rotor_variation[k].ct_scale == b.rotor_variation[k].ct_scale);
        mean_ct += 0.25 * a.rotor_variation[k].ct_scale;
        spread += std::fabs(a.rotor_variation[k].ct_scale - 1.0);
    }
    CHECK(mean_ct == Approx(1.0).epsilon(1e-9));
    CHECK(spread > 0.005);
    CHECK(c.rotor_variation[0].ct_scale != a.rotor_variation[0].ct_scale);
    // Open loop, the real-world spread makes a quad drift and turn; the ideal one doesn't.
    auto rate_after = [](const DroneParams& p) {
        Drone d(p, 0.8);
        RigidState s;
        s.position = {0.0, 0.0, -5.0};
        d.reset(s, 0.8);
        const double h = deriveStats(p).hover_throttle;
        for (int i = 0; i < 2000; ++i) {
            d.step({h, h, h, h}, kDt);
        }
        return d.state().rates.norm();
    };
    CHECK(rate_after(a) > 0.05);
    CHECK(rate_after(pavo20ProII4SIdeal()) < 1e-6);
}

TEST_CASE("sensor static errors: battery readings are off like a real board's", "[sensors][realism]") {
    SensorParams sp;
    sp.seed = 3;
    ImuModel imu(sp);
    double v = 0.0;
    double a = 0.0;
    for (int i = 0; i < 2000; ++i) {
        v = imu.batteryVoltage(16.0, kDt);
        a = imu.batteryCurrent(4.0, kDt);
    }
    CHECK(std::fabs(v - 16.0) < 0.6);
    CHECK(std::fabs(a - 4.0) < 0.8);
    CHECK((std::fabs(v - 16.0) > 1e-4 || std::fabs(a - 4.0) > 1e-4));
    // Gyro scale and misalignment: a pure roll reads a little on the other axes.
    Vec3 g;
    Vec3 acc;
    sp.gyro_noise_density = 0.0;
    sp.gyro_bias_turn_on = 0.0;
    sp.gyro_bias_walk = 0.0;
    ImuModel quiet(sp);
    quiet.sample({10.0, 0.0, 0.0}, {0.0, 0.0, -kGravity}, {0.0, 0.0, 0.0, 0.0}, kDt, g, acc);
    CHECK(g.x != Approx(10.0).epsilon(1e-9));
    CHECK(std::fabs(g.y) + std::fabs(g.z) > 1e-4);
}

TEST_CASE("a hard hit near a rotor nicks its prop", "[collision][realism]") {
    CollisionBox wall;
    wall.center = {1.0, 0.0, -1.0};  // face at x = 0.5
    wall.half = {0.5, 5.0, 5.0};
    CollisionBox floor;
    floor.center = {0.0, 0.0, 0.5};
    floor.half = {10.0, 10.0, 0.5};
    const auto world = std::make_shared<CollisionWorld>(std::vector<CollisionBox>{wall, floor});
    Drone d(pavo20ProII4SIdeal(), 0.8);
    RigidState s;
    s.position = {0.3, 0.0, -1.0};
    s.velocity = {8.0, 0.0, 0.0};
    d.reset(s, 0.8);
    d.environment().world = world;
    for (int i = 0; i < 800; ++i) {
        d.step({0.0, 0.0, 0.0, 0.0}, kDt);
    }
    // The front motors (2 and 4) hit the wall.
    CHECK(d.propDamage(1) + d.propDamage(3) > 0.05);
    CHECK(d.propDamage(0) + d.propDamage(2) < 1e-9);
}

TEST_CASE("a bigger duct tip gap gives less duct thrust", "[duct][realism]") {
    DroneSpec spec = pavo20ProII4SSpec();
    spec.frame.duct_tip_gap_mm = 0.5;
    const double tight = buildDrone(spec).prop.duct_gain;
    spec.frame.duct_tip_gap_mm = 2.5;
    const double loose = buildDrone(spec).prop.duct_gain;
    CHECK(tight > loose + 0.05);
}
