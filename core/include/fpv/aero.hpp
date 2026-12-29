#pragma once

// Rotor and body aerodynamics beyond the prop table (M1.2, requirements P9 to P12).
//
// propForces() gives thrust and torque of a prop in purely axial flow. This module adds
// what that table cannot see, per rotor and per step:
//
//  * Edgewise flow (translational lift). Flying sideways through the disc lowers the
//    induced velocity, so a fixed-pitch prop at the same rpm makes more thrust and
//    needs less torque. Uniform-inflow blade element theory with Glauert's momentum
//    relation, calibrated to the table's static point, gives the ratio to axial flow.
//  * Momentum (ram) drag. Air drawn through the disc is turned to the rotor axis, so its
//    in-plane momentum is lost: F = -k * mdot * V_inplane. A duct turns all of it (k = 1),
//    an open prop part of it. Plus the profile drag of the blades (H-force).
//  * Duct lip moment. In edgewise flow the windward lip of a duct (or the advancing side
//    of an open rotor, through flapping) lifts more, pitching the rotor away from the
//    airflow. This is the "balloon up" tendency of whoops in forward flight.
//  * Nearby surfaces. Ground effect (wake hits a surface), ceiling effect (intake
//    blocked by a surface, sucks the rotor toward it) and wall effect (a surface beside
//    the disc pulls the rotor sideways), all from the same plane geometry, so a tilted
//    rotor or a sloped surface works the same way.
//  * Vortex ring state and propwash. A rotor that moves along its own wake at about its
//    induced velocity re-ingests its tip vortices: mean thrust drops and the thrust of
//    each rotor fluctuates on its own. The wake is a lagged per-rotor state, so falling
//    back through the air a rotor pushed down a moment ago (dive recovery, flips at low
//    throttle) excites it too. Flying sideways out of the wake ends it.
//  * Body drag: quadratic per body axis from the frontal, side and top areas.
//
// Everything is per rotor and in closed form (a short fixed-point loop at most), so the
// 8 kHz loop stays cheap. Coefficients marked "estimate" are fitted from logs later.

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <random>
#include <vector>

#include "fpv/math.hpp"
#include "fpv/powertrain.hpp"

namespace fpv {

struct AeroParams {
    /// Body drag per axis (FRD): F = -(lin * v + quad * |v| * v), component-wise.
    /// The quadratic term is 0.5 rho Cd A of the frontal, side and top areas. The linear
    /// term is zero by default (rotor drag now carries the part linear in speed) and is
    /// kept for fitting.
    Vec3 drag_linear{0.0, 0.0, 0.0};
    Vec3 drag_quadratic{0.0025, 0.0028, 0.0030};

    /// Blade profile drag in edgewise flow (H-force): F = -k * n * V_inplane per rotor.
    double rotor_drag_coeff = 2.0e-5;  ///< N per (rev/s * m/s)

    /// True for ducted props (whoops). Changes the wake (the duct holds the far wake at
    /// the disc area, so v_i = sqrt(T / (rho A)) instead of sqrt(T / (2 rho A))).
    bool ducted = false;
    /// Share of the in-plane momentum of the disc mass flow that the rotor removes.
    /// 1 for a duct (it turns all of it); about 0.5 for an open prop (estimate).
    double ram_drag_factor = 0.5;
    /// Lip (or flapping) moment: M = k * mdot * V_inplane * R, pitching the rotor away
    /// from the airflow. Estimate: 0.3 ducted, 0.1 open.
    double lip_moment_coeff = 0.1;
    /// Speed (m/s) at which that moment levels off, 0 = never (linear, the theory above).
    /// The Pavo20 logs of 2026-12-29 show the moment growing fast up to 5 m/s, flattening
    /// after, and depending little on rpm; with a speed set it is
    /// k * sqrt(mdot * mdot_hover) * V / (1 + V_total / V0) * R, V the speed across the disc.
    double lip_moment_speed_ms = 0.0;
    /// The rolling moment in sideways flight as a share of the pitching one in forward flight.
    double lip_moment_side_share = 1.0;

    /// Edgewise thrust gain and torque relief from blade element momentum theory.
    bool translational_lift = true;
    /// Share of that gain (and torque relief) the rotor really gets. A duct shields the disc
    /// from the crossflow, so a whoop gains less than the open-rotor theory says.
    double translational_lift_share = 1.0;

    bool ground_effect = true;
    double ground_effect_max_gain = 1.5;
    /// Multirotor ground effect (Sanchez-Cuevas, Heredia and Ollero 2017): besides each
    /// rotor's own image (Cheeseman-Bennett), the wakes of the neighbours meet under the
    /// frame and push up on it, so the cushion is stronger and reaches further. Needs the
    /// motor spacing; with spacing 0 the single-rotor formula is used.
    double rotor_spacing_side_m = 0.0;  ///< d: motor to its neighbour along a side
    double rotor_spacing_diag_m = 0.0;  ///< b: motor to the opposite motor
    double ground_effect_kb = 2.0;      ///< body (fountain) factor, fitted per frame
    /// Ceiling: gain = 1 / (1 - k (R/h)^2). Small-rotor experiments show a stronger and
    /// longer-reaching effect than ground effect at the same distance (estimate).
    bool ceiling_effect = true;
    double ceiling_effect_coeff = 0.125;
    double ceiling_effect_max_gain = 1.5;
    /// Wall: sideways pull of k * T * (R/d)^2 toward a surface beside the disc (estimate).
    bool wall_effect = true;
    double wall_effect_coeff = 0.04;
    /// Surfaces further than this many rotor radii are ignored.
    double surface_range_radii = 12.0;
    /// Map surfaces are found by ray casts from each rotor at this rate (furniture, edges,
    /// partial cover); the infinite planes are used only without a collision map.
    double surface_ray_hz = 500.0;
    /// Low-pass on each rotor's surface thrust gain, so ray updates and edges blend in.
    double surface_smooth_tau_s = 0.005;
    /// Turbulence near surfaces: the wake bouncing off a floor, wall or ceiling comes back
    /// as gusts, so a quad close to a surface shakes far more than in free air (flight tests
    /// measured over 20 times the acceleration variance). Standard deviations at full
    /// proximity (about 1.5 rotor radii), as shares of the rotor's thrust.
    bool surface_turbulence = true;
    double surface_turb_thrust = 0.06;
    double surface_turb_side = 0.04;
    double surface_turb_tau_s = 0.025;

    /// Vortex ring state / propwash.
    bool vortex_ring = true;
    double vrs_thrust_loss = 0.25;   ///< mean thrust loss at full intensity
    double vrs_thrust_noise = 0.20;  ///< thrust fluctuation (standard deviation) at full intensity
    double vrs_noise_tau_s = 0.015;  ///< correlation time of the fluctuation (about 10 Hz)
    double wake_tau_s = 0.20;        ///< how long a rotor's wake lingers
    /// Sideways speed, in induced velocities, at which the rotor leaves its wake.
    double vrs_escape_ratio = 0.8;

    /// Wake particles: the quad drops a puff of its downwash every interval; the puffs drift
    /// with the induced velocity, spread and slow down. A rotor that meets an older puff
    /// (diving back through the air it pushed down, a tight orbit, an S-turn) sees its
    /// velocity as extra inflow and its turbulence as propwash.
    bool wake_particles = true;
    double wake_emit_interval_s = 0.01;
    double wake_life_s = 1.5;
    double wake_slow_tau_s = 0.6;     ///< the puff's velocity decays to the ambient air
    double wake_spread_m_per_s = 0.4; ///< radius growth by turbulent mixing
    double wake_min_age_s = 0.1;      ///< younger puffs belong to the rotor's own wake (RotorWake)
    double wake_turbulence = 0.15;    ///< thrust fluctuation (std) in a puff as strong as the induced velocity
    double wake_field_hz = 1000.0;    ///< how often each rotor samples the puffs

    uint32_t noise_seed = 1;
};

/// First-order (Ornstein-Uhlenbeck) noise: unit variance, correlation time tau.
struct OuNoise {
    double x = 0.0;
    double step(double tau, double gauss, double dt) {
        const double k = std::min(dt / std::max(tau, 1e-6), 1.0);
        x += -x * k + std::sqrt(2.0 * k) * gauss;
        return x;
    }
};

/// A flat surface for ground, ceiling and wall effects. World NED; the normal points
/// into the free air. Planes are infinite, which is exact for a convex room.
struct AeroPlane {
    Vec3 point;
    Vec3 normal{0.0, 0.0, -1.0};
    /// Share of the rotor the surface covers (ray casts: a rotor half over a table edge).
    double weight = 1.0;
};

/// Edgewise-flow correction for one prop, relative to the axial table at the same rpm.
struct EdgewiseResult {
    double thrust_ratio = 1.0;
    double torque_ratio = 1.0;
    double v_induced = 0.0;  ///< m/s at the disc, in this flow
};

/// `v_axial` along the rotor axis (positive = climb, air arriving from the front),
/// `v_inplane` the edgewise speed magnitude, `omega` in rad/s.
EdgewiseResult edgewiseFlow(const PropParams& p, bool ducted, double omega, double v_axial, double v_inplane);

/// Induced velocity at the disc in hover-like flow for `thrust` N.
double inducedVelocity(const PropParams& p, bool ducted, double thrust, double air_density);

/// Combined effect of nearby surfaces on one rotor.
struct SurfaceResult {
    double thrust_gain = 1.0;
    Vec3 force_world;        ///< wall pull
    double proximity = 0.0;  ///< 0..1, how close the nearest surfaces are (for turbulence)
};

/// Thrust ratio in ground effect at height `h` along the wake (Cheeseman-Bennett, plus the
/// multirotor terms when the spacing is set), capped at the maximum gain.
double groundEffectGain(const AeroParams& a, double radius, double h);

/// `axis_world` is the rotor's thrust direction (unit, world).
SurfaceResult surfaceEffect(const AeroParams& a, double radius, const Vec3& rotor_world, const Vec3& axis_world,
                            double thrust, const std::vector<AeroPlane>& planes);

/// Smoothly 0 below `edge0`, 1 above `edge1`.
double smoothstep(double edge0, double edge1, double x);

/// Vortex ring intensity 0..1 for a rotor moving at `along` m/s along its wake and
/// `across` m/s sideways to it, with induced velocity `v_ref`.
double vortexRingIntensity(const AeroParams& a, double along, double across, double v_ref);

/// Per-rotor aerodynamic state: the lagged wake and the propwash noise.
class RotorWake {
public:
    void reset() {
        wake_ = {};
        noise_ = 0.0;
        intensity_ = 0.0;
    }

    /// Advances the wake and returns the VRS intensity. `air_dir_world` is where this
    /// rotor pushes air (unit), `v_induced` its induced velocity, `v_rotor_air_world` the
    /// rotor's velocity relative to the ambient air.
    double update(const AeroParams& a, const Vec3& air_dir_world, double v_induced, const Vec3& v_rotor_air_world,
                  double dt);

    /// Advances the band-limited noise; returns a unit-variance sample.
    double noise(const AeroParams& a, std::mt19937& rng, double dt);

    [[nodiscard]] double intensity() const { return intensity_; }
    [[nodiscard]] const Vec3& wake() const { return wake_; }

private:
    Vec3 wake_;  ///< lagged velocity of the air this rotor pushed (world)
    double noise_ = 0.0;
    double intensity_ = 0.0;
    std::normal_distribution<double> normal_{0.0, 1.0};
};

}  // namespace fpv
