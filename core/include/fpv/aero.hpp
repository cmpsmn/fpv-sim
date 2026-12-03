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

#include <array>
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

    /// Edgewise thrust gain and torque relief from blade element momentum theory.
    bool translational_lift = true;

    bool ground_effect = true;
    double ground_effect_max_gain = 1.35;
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

    /// Vortex ring state / propwash.
    bool vortex_ring = true;
    double vrs_thrust_loss = 0.25;   ///< mean thrust loss at full intensity
    double vrs_thrust_noise = 0.20;  ///< thrust fluctuation (standard deviation) at full intensity
    double vrs_noise_tau_s = 0.015;  ///< correlation time of the fluctuation (about 10 Hz)
    double wake_tau_s = 0.20;        ///< how long a rotor's wake lingers
    /// Sideways speed, in induced velocities, at which the rotor leaves its wake.
    double vrs_escape_ratio = 0.8;

    uint32_t noise_seed = 1;
};

/// A flat surface for ground, ceiling and wall effects. World NED; the normal points
/// into the free air. Planes are infinite, which is exact for a convex room.
struct AeroPlane {
    Vec3 point;
    Vec3 normal{0.0, 0.0, -1.0};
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
    Vec3 force_world;  ///< wall pull
};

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
