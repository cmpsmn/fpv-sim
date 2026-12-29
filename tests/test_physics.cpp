#include <catch2/catch_approx.hpp>
#include <catch2/catch_test_macros.hpp>

#include <cmath>
#include <cstring>

#include "fpv/analysis.hpp"
#include "fpv/battery.hpp"
#include "fpv/drone.hpp"
#include "fpv/math.hpp"
#include "fpv/powertrain.hpp"
#include "fpv/presets.hpp"

using Catch::Approx;
using namespace fpv;

TEST_CASE("quaternion rotates and integrates", "[math]") {
    const Quat q = Quat::fromEuler(0.0, 0.0, kPi / 2.0);  // yaw 90 deg: body x points east
    const Vec3 v = q.rotate({1.0, 0.0, 0.0});
    CHECK(v.x == Approx(0.0).margin(1e-12));
    CHECK(v.y == Approx(1.0));
    const Vec3 back = q.rotateInv(v);
    CHECK(back.x == Approx(1.0));

    // A constant roll rate of 1 rad/s for 1 s gives 1 rad of roll.
    Quat a;
    for (int i = 0; i < 8000; ++i) {
        a = a.integrated({1.0, 0.0, 0.0}, 1.0 / 8000.0);
    }
    const Vec3 right = a.rotate({0.0, 1.0, 0.0});
    CHECK(right.y == Approx(std::cos(1.0)).margin(1e-9));
    CHECK(right.z == Approx(std::sin(1.0)).margin(1e-9));
}

TEST_CASE("battery sags under load and recovers", "[battery]") {
    BatteryParams bp;
    bp.cells = 4;
    bp.chemistry = Chemistry::LiHV;
    bp.capacity_mah = 650.0;
    Battery b(bp, 1.0);
    CHECK(b.openCircuitVoltage() == Approx(4 * 4.35));

    const double v0 = b.terminalVoltage(0.0);
    const double v_punch = b.terminalVoltage(30.0);
    CHECK(v0 - v_punch == Approx(30.0 * (4 * bp.r_cell_ohm + bp.r_wiring_ohm)));

    for (int i = 0; i < 2000; ++i) {
        b.step(30.0, 0.001);  // 2 s at 30 A
    }
    const double sagged = b.terminalVoltage(0.0);
    CHECK(sagged < v0);
    CHECK(b.consumedMah() == Approx(30.0 * 2.0 / 3.6));
    for (int i = 0; i < 30000; ++i) {
        b.step(0.0, 0.001);  // rest 30 s
    }
    CHECK(b.terminalVoltage(0.0) > sagged);  // polarisation recovers
}

TEST_CASE("battery resistance rises as the pack empties", "[battery]") {
    BatteryParams bp;
    bp.cells = 4;
    bp.chemistry = Chemistry::LiHV;
    bp.capacity_mah = 650.0;
    bp.r_cell_ohm = 0.016;
    bp.r_low_soc_gain = 2.0;
    const Battery full(bp, 1.0);
    const Battery low(bp, 0.15);
    CHECK(full.resistanceFactor() == Approx(1.0));
    // The flash log: about 15 mOhm per cell full, 35 to 50 near the 3.5 V warning.
    CHECK(bp.r_cell_ohm * low.resistanceFactor() > 0.035);
    CHECK(bp.r_cell_ohm * low.resistanceFactor() < 0.050);
    const double sag_full = full.openCircuitVoltage() - full.terminalVoltage(10.0);
    const double sag_low = low.openCircuitVoltage() - low.terminalVoltage(10.0);
    CHECK(sag_low > 2.0 * sag_full);
    // Settled sag adds the polarisation drop.
    CHECK(full.steadyVoltage(10.0) < full.terminalVoltage(10.0));
}

TEST_CASE("prop thrust scales with rpm squared and drops with advance ratio", "[prop]") {
    PropParams pp;
    const double w = rpmToRadS(30000.0);
    const PropForces f1 = propForces(pp, w, 0.0, kAirDensitySeaLevel);
    const PropForces f2 = propForces(pp, 2.0 * w, 0.0, kAirDensitySeaLevel);
    CHECK(f2.thrust_n == Approx(4.0 * f1.thrust_n));
    CHECK(f2.torque_nm == Approx(4.0 * f1.torque_nm));

    const PropForces climb = propForces(pp, w, 5.0, kAirDensitySeaLevel);
    const PropForces descend = propForces(pp, w, -2.0, kAirDensitySeaLevel);
    CHECK(climb.thrust_n < f1.thrust_n);
    CHECK(descend.thrust_n > f1.thrust_n);
}

TEST_CASE("motor reaches the no-load speed and brakes actively", "[motor]") {
    MotorParams mp;
    PropParams none;
    none.ct0 = 0.0;
    none.cp0 = 0.0;
    none.inertia = 0.0;
    MotorEsc m(mp, EscParams{}, none);
    for (int i = 0; i < 80000; ++i) {
        m.step(1.0, 10.0, 0.0, 1.0 / 8000.0);
    }
    // No-load speed is just under Kv * V because of the no-load current.
    const double ideal = rpmToRadS(mp.kv_rpm_per_v * 10.0);
    CHECK(m.omega() < ideal);
    CHECK(m.omega() > 0.97 * ideal);
    CHECK(m.phaseCurrent() == Approx(mp.no_load_current_a).epsilon(0.05));

    // Chop the throttle: with damped light the current reverses and slows the rotor
    // faster than friction alone would.
    MotorEsc braked = m;
    EscParams no_brake;
    no_brake.active_braking = false;
    MotorEsc coast(mp, no_brake, none);
    coast = m;  // same state
    braked.step(0.0, 10.0, 0.0, 1.0 / 8000.0);
    CHECK(braked.phaseCurrent() < 0.0);
}

TEST_CASE("a punch-out is current limited by the ESC, so the pack sags without a spike", "[motor][drone]") {
    // Simon (2026-12-11): punch-outs glitched and the cell voltage jumped. Stepping the
    // duty from hover to full drew ~94 A (2.1 V/cell) and the chop pushed ~10 A back
    // (4.55 V/cell). Real ESCs cap the power while the rotor is slow and the pack barely sees the braking.
    Drone d(pavo20ProII4SIdeal(), 1.0);
    RigidState s;
    s.position = {0.0, 0.0, -5.0};
    d.reset(s, 1.0);
    const double dt = 1.0 / 8000.0;
    const double rest_v = d.battery().terminalVoltage(0.0);
    double min_v = 1e9;
    double max_v = 0.0;
    double max_a = 0.0;
    for (int i = 0; i < 8000 * 2; ++i) {
        const double t = i * dt;
        const double c = t < 0.8 ? 0.45 : (t < 1.3 ? 1.0 : 0.2);
        d.step({c, c, c, c}, dt);
        if (t > 0.5) {
            min_v = std::min(min_v, d.sensors().battery_v);
            max_v = std::max(max_v, d.sensors().battery_v);
            max_a = std::max(max_a, d.sensors().battery_a);
        }
    }
    CHECK(max_a < 55.0);           // ~47 A peak, ~33 A steady full throttle
    CHECK(min_v / 4.0 > 3.1);      // no collapse below ~3.2 V/cell
    CHECK(max_v < rest_v + 0.4);   // the chop doesn't lift the pack far above rest
}

TEST_CASE("Pavo20 preset derived stats are in the reviewed range", "[presets]") {
    const DroneSpec spec = pavo20ProII4SSpec();
    const DroneParams p = buildDrone(spec);
    const DerivedStats s = deriveStats(p, throttleMapFromCli(spec.betaflight_cli));
    // Simon's quad on the scale: 188.55 g with the pack.
    CHECK(s.all_up_mass_kg == Approx(0.18855).margin(0.001));
    // His flash log (validation/pavo20/2026-12-03): slow indoor cruise at about 26k rpm
    // and 4.2 to 4.65 A, motor output 36 to 43 %, and 7:30 to the 3.5 V per cell warning.
    // Hover needs a little less than that cruise. A SITL hover (fpv-headless, 560 s)
    // reads 3.6 to 4.4 A and reaches 14.0 V loaded after about 7:25 of flight; this
    // smooth steady-state estimate has no control activity, so it lasts longer.
    CHECK(s.thrust_to_weight > 4.0);
    CHECK(s.thrust_to_weight < 6.5);
    // fpv-fit puts pure hover a little below the logs' 26k rpm cruise (which is tilted).
    CHECK(s.hover_rpm > 24000.0);
    CHECK(s.hover_rpm < 26500.0);
    // With cold motors; warm ones take about 8 % more, as in the logs (3.64 A at 25.2k rpm).
    CHECK(s.hover_current_a > 3.2);
    CHECK(s.hover_current_a < 4.5);
    // DShot duty in his logs: 0.41 to 0.43 on a full pack, 0.465 at 14.1 V; this is at
    // half charge.
    CHECK(s.hover_throttle > 0.41);
    CHECK(s.hover_throttle < 0.47);
    // His throttle curve (thr_hover 63 at mid, thr_expo 90, limit scaled to 60 %) puts
    // that duty near mid stick, where he hovers in real life.
    CHECK(s.hover_stick > 0.40);
    CHECK(s.hover_stick < 0.65);
    // Battery refitted 2026-12-29 so that this lands near his 7:30.
    CHECK(s.flight_time_hover_min > 7.0);
    CHECK(s.flight_time_hover_min < 10.0);
}

namespace {

RigidState restingOnFloor() {
    RigidState s;
    s.position = {0.0, 0.0, -0.015};  // contact points just touching z = 0
    return s;
}

}  // namespace

TEST_CASE("drone rests on the floor and its accelerometer reads 1 g up", "[drone]") {
    Drone d(pavo20ProII4SIdeal());
    d.reset(restingOnFloor());
    const double dt = 1.0 / 8000.0;
    for (int i = 0; i < 16000; ++i) {
        d.step({0.0, 0.0, 0.0, 0.0}, dt);
    }
    CHECK(d.onGround());
    CHECK(std::fabs(d.state().velocity.z) < 1e-3);
    CHECK(d.sensors().accel.z == Approx(-kGravity).epsilon(0.01));
    CHECK(d.state().rates.norm() < 1e-6);
}

TEST_CASE("drone falls freely with motors off", "[drone]") {
    Drone d(pavo20ProII4SIdeal());
    RigidState s;
    s.position = {0.0, 0.0, -10.0};
    d.reset(s);
    const double dt = 1.0 / 8000.0;
    for (int i = 0; i < 2400; ++i) {
        d.step({0.0, 0.0, 0.0, 0.0}, dt);  // 0.3 s
    }
    // Drag is small at 3 m/s, so this is close to g * t.
    CHECK(d.state().velocity.z == Approx(kGravity * 0.3).epsilon(0.03));
    // In free fall the accelerometer reads only drag, which pushes up (negative z).
    CHECK(d.sensors().accel.z < 0.0);
    CHECK(d.sensors().accel.norm() < 1.0);
}

TEST_CASE("hover duty from the analysis holds the drone in the air", "[drone]") {
    DroneParams p = pavo20ProII4SIdeal();
    p.aero.vrs_thrust_noise = 0.0;  // it sinks into its own wake during the spin-up
    p.aero.wake_particles = false;
    Drone d(p, 0.5);
    RigidState s;
    s.position = {0.0, 0.0, -2.0};  // out of ground effect
    d.reset(s, 0.5);
    // A fresh start has no polarisation sag yet, so hover on the punch voltage
    // (deriveStats hovers on the settled one).
    double lo = 0.0;
    double hi = 1.0;
    for (int it = 0; it < 40; ++it) {
        const double mid = 0.5 * (lo + hi);
        (kMotorCount * steadyState(p, mid, 0.5, false).thrust_n < p.totalMass() * kGravity ? lo : hi) = mid;
    }
    const double duty = 0.5 * (lo + hi);
    CHECK(duty < deriveStats(p).hover_throttle);
    const double dt = 1.0 / 8000.0;
    for (int i = 0; i < 4000; ++i) {
        d.step({duty, duty, duty, duty}, dt);
    }
    // Motors spin up within the first half second (it sinks a little meanwhile); after
    // that thrust should match weight, so the vertical speed stops changing.
    const double v_half = d.state().velocity.z;
    for (int i = 0; i < 4000; ++i) {
        d.step({duty, duty, duty, duty}, dt);
    }
    CHECK(std::fabs(d.state().velocity.z - v_half) < 0.1);  // < 0.02 g average
    CHECK(std::fabs(d.state().velocity.z) < 0.9);
    CHECK(d.state().rates.norm() < 1e-6);  // symmetric commands: no rotation
}

TEST_CASE("differential thrust rolls the right way", "[drone]") {
    const DroneParams p = pavo20ProII4SIdeal();
    Drone d(p, 0.5);
    RigidState s;
    s.position = {0.0, 0.0, -2.0};
    d.reset(s, 0.5);
    const double h = deriveStats(p).hover_throttle;
    const double dt = 1.0 / 8000.0;
    // Left motors (3, 4) faster: roll right (positive p in FRD), like Betaflight's mixer.
    for (int i = 0; i < 400; ++i) {
        d.step({h - 0.05, h - 0.05, h + 0.05, h + 0.05}, dt);
    }
    CHECK(d.state().rates.x > 0.5);
    CHECK(std::fabs(d.state().rates.y) < 0.05 * d.state().rates.x);

    // Motors 1 and 4 (CW) faster: their reaction yaws the body CCW, nose left (negative r).
    Drone y(p, 0.5);
    y.reset(s, 0.5);
    for (int i = 0; i < 400; ++i) {
        y.step({h + 0.05, h - 0.05, h - 0.05, h + 0.05}, dt);
    }
    CHECK(y.state().rates.z < -0.2);
}

TEST_CASE("simulation is deterministic", "[drone]") {
    auto run = [] {
        Drone d(pavo20ProII4SIdeal());
        d.reset(restingOnFloor());
        const double dt = 1.0 / 8000.0;
        for (int i = 0; i < 24000; ++i) {
            const double t = i * dt;
            const double c = 0.3 + 0.1 * std::sin(7.0 * t);
            d.step({c, c + 0.02 * std::sin(t), c, c - 0.01}, dt);
        }
        return d.state();
    };
    const RigidState a = run();
    const RigidState b = run();
    CHECK(std::memcmp(&a, &b, sizeof(RigidState)) == 0);
}
