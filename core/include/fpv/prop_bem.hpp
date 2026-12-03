#pragma once

// Blade element momentum (BEM) model for small fixed-pitch props (requirements P7, P8).
//
// From diameter, pitch and blade count (plus a generic small-prop blade shape and a low
// Reynolds number airfoil) it computes thrust and power coefficients over advance ratio:
//   C_T(J) = T / (rho n^2 D^4),  C_P(J) = 2 pi Q / (rho n^2 D^5),  J = V_axial / (n D)
// The flight model then looks these up in a table, so the per-step cost is a lookup.
//
// Per annulus the induced velocity is solved so blade-element thrust equals momentum
// thrust (with Prandtl tip and hub loss). Swirl is ignored, which is fine at the low
// disc loadings of props this size. In descent (J < 0) the momentum relation is kept
// in its |V + v_i| form down to J = -3 (the windmill-brake state of a steep dive at idle);
// the vortex ring state in between is a separate aero effect (aero.hpp).

#include <array>

namespace fpv {

struct BladeGeometry {
    double diameter_m = 0.05588;
    double pitch_m = 0.0381;  ///< geometric pitch (advance per revolution)
    int blades = 3;
    double hub_ratio = 0.18;      ///< hub radius / tip radius
    double chord_root = 0.22;     ///< chord / tip radius at the hub
    double chord_tip = 0.12;      ///< chord / tip radius at the tip
};

/// Airfoil at the Reynolds numbers of 2 to 3 inch props (roughly 20k to 60k).
struct AirfoilParams {
    double lift_slope = 5.2;      ///< per rad, below 2 pi at low Reynolds numbers
    double zero_lift_deg = -2.5;  ///< cambered section lifts at zero geometric angle
    double cl_max = 1.05;
    double cl_min = -0.7;
    double cd0 = 0.030;
    double cd_k = 0.060;          ///< Cd = cd0 + k (Cl - cl_min_drag)^2
    double cl_min_drag = 0.2;
    double cd_stall = 1.2;        ///< flat-plate drag coefficient used past stall
};

/// C_T and C_P sampled on a uniform advance-ratio grid.
struct PropTable {
    static constexpr int kPoints = 85;
    static constexpr double kJMin = -3.0;
    static constexpr double kJStep = 0.05;  ///< so the grid ends at J = 1.2
    std::array<double, kPoints> ct{};
    std::array<double, kPoints> cp{};
    bool valid = false;

    /// Linear interpolation; clamps J to the grid.
    void lookup(double j, double& ct_out, double& cp_out) const;
    [[nodiscard]] double ctStatic() const { return interp(ct, 0.0); }
    [[nodiscard]] double cpStatic() const { return interp(cp, 0.0); }
    /// Advance ratio where thrust reaches zero (or the grid end).
    [[nodiscard]] double jZeroThrust() const;

private:
    [[nodiscard]] static double interp(const std::array<double, kPoints>& a, double j);
};

/// Thrust (N) and drag torque (Nm) from BEM at one operating point. Exposed for tests.
void bemPoint(const BladeGeometry& g, const AirfoilParams& af, double omega, double v_axial, double rho,
              double& thrust, double& torque);

/// Builds the coefficient table for a prop geometry.
PropTable buildPropTable(const BladeGeometry& g, const AirfoilParams& af = {});

}  // namespace fpv
