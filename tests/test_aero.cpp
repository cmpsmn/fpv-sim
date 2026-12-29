#include <catch2/catch_approx.hpp>
#include <catch2/catch_test_macros.hpp>

#include <cmath>

#include "fpv/aero.hpp"
#include "fpv/analysis.hpp"
#include "fpv/drone.hpp"
#include "fpv/presets.hpp"

using Catch::Approx;
using namespace fpv;

namespace {

constexpr double kDt = 1.0 / 8000.0;

/// Nose-down pitch by `deg` degrees.
Quat pitchedDown(double deg) {
    const double a = -deg * kPi / 180.0 / 2.0;
    return {std::cos(a), 0.0, std::sin(a), 0.0};
}

}  // namespace

TEST_CASE("edgewise flow adds thrust and relieves torque at the same rpm", "[aero]") {
    const DroneParams p = pavo20ProII4SIdeal();
    const double omega = rpmToRadS(27000.0);
    const EdgewiseResult hover = edgewiseFlow(p.prop, true, omega, 0.0, 0.0);
    CHECK(hover.thrust_ratio == Approx(1.0));
    CHECK(hover.torque_ratio == Approx(1.0));
    // Duct: v_i = sqrt(T / (rho A)) at the static point.
    const double t_static = p.prop.ct0 * p.prop.ct_scale * kAirDensitySeaLevel * std::pow(omega / (2.0 * kPi), 2.0) *
                            std::pow(p.prop.diameter_m, 4.0);
    CHECK(hover.v_induced == Approx(inducedVelocity(p.prop, true, t_static, kAirDensitySeaLevel)).epsilon(0.02));

    const EdgewiseResult slow = edgewiseFlow(p.prop, true, omega, 0.0, 5.0);
    const EdgewiseResult fast = edgewiseFlow(p.prop, true, omega, 0.0, 12.0);
    CHECK(slow.thrust_ratio > 1.02);
    CHECK(fast.thrust_ratio > slow.thrust_ratio);
    CHECK(fast.thrust_ratio < 1.6);
    // Torque stays close: less induced power per newton, a bit more profile power.
    CHECK(slow.torque_ratio == Approx(1.0).margin(0.1));
    CHECK(slow.thrust_ratio / slow.torque_ratio > 1.0);
    CHECK(fast.v_induced < slow.v_induced);
    CHECK(slow.v_induced < hover.v_induced);
}

TEST_CASE("prop drags like a plate below the table, even when stopped", "[aero][prop]") {
    const DroneParams p = pavo20ProII4SIdeal();
    const double omega = rpmToRadS(9000.0);
    const double nd = omega / (2.0 * kPi) * p.prop.diameter_m;
    // Continuous at the table edge.
    const PropForces in = propForces(p.prop, omega, PropTable::kJMin * nd * 0.999, kAirDensitySeaLevel);
    const PropForces out = propForces(p.prop, omega, PropTable::kJMin * nd * 1.001, kAirDensitySeaLevel);
    CHECK(out.thrust_n == Approx(in.thrust_n).epsilon(0.01));
    // A stopped prop in a 10 m/s descent still pushes up; in a climb it does nothing.
    CHECK(propForces(p.prop, 0.0, -10.0, kAirDensitySeaLevel).thrust_n > 0.01);
    CHECK(propForces(p.prop, 0.0, -10.0, kAirDensitySeaLevel).torque_nm == 0.0);
    CHECK(propForces(p.prop, 0.0, 10.0, kAirDensitySeaLevel).thrust_n == 0.0);
}

TEST_CASE("surfaces: ground, ceiling and wall effect", "[aero]") {
    AeroParams a;
    const double r = 0.028;
    const std::vector<AeroPlane> floor{{{0.0, 0.0, 0.0}, {0.0, 0.0, -1.0}}};
    const Vec3 up{0.0, 0.0, -1.0};

    // Level over the floor: Cheeseman-Bennett.
    const double h = 0.05;
    const SurfaceResult g = surfaceEffect(a, r, {0.0, 0.0, -h}, up, 1.0, floor);
    const double k = r / (4.0 * h);
    CHECK(g.thrust_gain == Approx(1.0 / (1.0 - k * k)));
    CHECK(g.force_world.norm() == Approx(0.0));
    // Knife edge over the floor: the wake misses it, no ground effect.
    const SurfaceResult side = surfaceEffect(a, r, {0.0, 0.0, -h}, {0.0, 1.0, 0.0}, 1.0, floor);
    CHECK(side.thrust_gain == Approx(1.0));
    // Upside down near the floor: the intake faces it, so it is a "ceiling".
    const SurfaceResult inverted = surfaceEffect(a, r, {0.0, 0.0, -h}, {0.0, 0.0, 1.0}, 1.0, floor);
    CHECK(inverted.thrust_gain > 1.0);

    // Ceiling 4 cm above a level rotor; stronger closer, gone far away.
    const std::vector<AeroPlane> ceiling{{{0.0, 0.0, -3.0}, {0.0, 0.0, 1.0}}};
    const double near = surfaceEffect(a, r, {0.0, 0.0, -2.96}, up, 1.0, ceiling).thrust_gain;
    const double nearer = surfaceEffect(a, r, {0.0, 0.0, -2.98}, up, 1.0, ceiling).thrust_gain;
    const double far = surfaceEffect(a, r, {0.0, 0.0, -2.0}, up, 1.0, ceiling).thrust_gain;
    CHECK(near > 1.02);
    CHECK(nearer > near);
    CHECK(far == Approx(1.0));

    // Wall 5 cm to the right (+y) of a level rotor: pulled toward it, in the rotor plane.
    const std::vector<AeroPlane> wall{{{0.0, 1.0, 0.0}, {0.0, -1.0, 0.0}}};
    const SurfaceResult w = surfaceEffect(a, r, {0.0, 0.95, -2.0}, up, 1.0, wall);
    CHECK(w.thrust_gain == Approx(1.0));
    CHECK(w.force_world.y > 0.0);
    CHECK(std::fabs(w.force_world.z) < 1e-12);
    CHECK(w.force_world.y < 0.05);  // a nudge, not a magnet
}

TEST_CASE("vortex ring state sits around one induced velocity of descent", "[aero]") {
    AeroParams a;
    const double vi = 10.0;
    CHECK(vortexRingIntensity(a, 0.0, 0.0, vi) == 0.0);    // hover
    CHECK(vortexRingIntensity(a, -5.0, 0.0, vi) == 0.0);   // climb
    CHECK(vortexRingIntensity(a, 10.0, 0.0, vi) == Approx(1.0));
    CHECK(vortexRingIntensity(a, 30.0, 0.0, vi) == 0.0);   // windmill brake state
    // Sideways speed blows the wake away.
    CHECK(vortexRingIntensity(a, 10.0, 10.0, vi) < 0.25);
}

TEST_CASE("descending into its own wake costs thrust and shakes the quad", "[aero][drone]") {
    const DroneParams p = pavo20ProII4SIdeal();
    const double duty = deriveStats(p).hover_throttle;
    auto run = [&](double v_down, double& mean_thrust, double& rate_noise) {
        Drone d(p, 0.8);
        RigidState s;
        s.position = {0.0, 0.0, -50.0};
        d.reset(s, 0.8);
        mean_thrust = 0.0;
        rate_noise = 0.0;
        int n = 0;
        // Held level for 1 s (wake settles, thrust averaged over the second half), then
        // let go for 0.1 s with symmetric commands: any rotation comes from the rotors'
        // independent fluctuations.
        for (int i = 0; i < 8800; ++i) {
            RigidState& st = d.mutableState();
            if (i < 8000) {
                st.rates = {};
                st.attitude = {};
            }
            st.velocity = {0.0, 0.0, v_down};
            st.position = {0.0, 0.0, -50.0};
            d.step({duty, duty, duty, duty}, kDt);
            if (i >= 4000 && i < 8000) {
                mean_thrust += d.totalThrust();
                ++n;
            }
        }
        rate_noise = d.state().rates.norm();
        mean_thrust /= n;
    };
    double clean_t = 0.0;
    double clean_w = 0.0;
    run(0.0, clean_t, clean_w);
    double vrs_t = 0.0;
    double vrs_w = 0.0;
    const double vi = inducedVelocity(p.prop, p.aero.ducted, 0.25 * clean_t, kAirDensitySeaLevel);
    run(vi, vrs_t, vrs_w);
    CHECK(vrs_t < 0.9 * clean_t);
    CHECK(clean_w < 1e-6);   // symmetric and steady: no rotation
    CHECK(vrs_w > 0.2);      // rotors fluctuate independently: the quad gets kicked around
}

TEST_CASE("forward flight: ram drag slows it and the duct lips pitch it up", "[aero][drone]") {
    const DroneParams p = pavo20ProII4SIdeal();
    REQUIRE(p.aero.ducted);
    const double duty = deriveStats(p).hover_throttle;

    // Level, moving forward at 8 m/s: drag decelerates it and the nose comes up.
    Drone d(p, 0.8);
    RigidState s;
    s.position = {0.0, 0.0, -10.0};
    d.reset(s, 0.8);
    for (int i = 0; i < 4000; ++i) {  // spin up in place
        d.mutableState().velocity = {};
        d.mutableState().rates = {};
        d.mutableState().position = s.position;
        d.step({duty, duty, duty, duty}, kDt);
    }
    d.mutableState().velocity = {8.0, 0.0, 0.0};
    for (int i = 0; i < 400; ++i) {  // 50 ms
        d.step({duty, duty, duty, duty}, kDt);
    }
    CHECK(d.state().velocity.x < 7.9);
    CHECK(d.state().rates.y > 0.3);  // nose up (positive pitch rate in FRD)

    // Held at a steep angle with altitude held: plausible whoop speeds.
    auto cruise = [&](double tilt_deg) {
        Drone c(p, 0.8);
        RigidState cs;
        cs.position = {0.0, 0.0, -20.0};
        cs.attitude = pitchedDown(tilt_deg);
        c.reset(cs, 0.8);
        double integ = 0.0;
        double cmd = duty;
        for (int i = 0; i < 8000 * 10; ++i) {
            RigidState& st = c.mutableState();
            st.attitude = pitchedDown(tilt_deg);
            st.rates = {};
            integ += st.velocity.z * kDt;
            cmd = clamp(duty + 0.08 * st.velocity.z + 0.05 * integ, 0.0, 1.0);
            c.step({cmd, cmd, cmd, cmd}, kDt);
        }
        return c.state().velocity.x;
    };
    const double v45 = cruise(45.0);
    const double v75 = cruise(75.0);
    CHECK(v45 > 5.0);
    // The outdoor logs of 2026-12-29 show far less drag than the first estimates did.
    CHECK(v45 < 22.0);
    CHECK(v75 > v45 + 3.0);
    CHECK(v75 < 35.0);
}
