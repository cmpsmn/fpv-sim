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
    /// Reynolds-number effect on profile drag: cd0 * (re_ref / Re)^re_exponent, with Re of
    /// the section chord and relative speed. Small props run at Re 10k to 50k, where the
    /// laminar boundary layer makes drag grow fast as Re falls (Deters, Ananda and Selig
    /// 2014; Brandt and Selig 2011). 0 disables it.
    double re_ref = 40000.0;
    double re_exponent = 0.5;
    double kinematic_viscosity = 1.5e-5;  ///< m^2/s, air at about 20 C
};

/// C_T and C_P sampled on a uniform advance-ratio grid at a reference speed, plus static
/// Reynolds-number factors over rotor speed: C(J, n) = C_ref(J) * f(n). Separable is a good
/// approximation for the small Reynolds range of one prop, and keeps the per-step cost at
/// two lookups.
struct PropTable {
    static constexpr int kPoints = 85;
    static constexpr double kJMin = -3.0;
    static constexpr double kJStep = 0.05;  ///< so the grid ends at J = 1.2
    std::array<double, kPoints> ct{};
    std::array<double, kPoints> cp{};
    bool valid = false;

    static constexpr int kSpeeds = 10;
    /// Rotor speeds (rev/s) of the Reynolds factors; the grid is built at `ref_speed`.
    static constexpr std::array<double, kSpeeds> kSpeedGrid{50.0, 100.0, 150.0, 200.0, 300.0,
                                                           400.0, 500.0, 650.0, 800.0, 1000.0};
    double ref_speed = 500.0;
    std::array<double, kSpeeds> re_ct{1, 1, 1, 1, 1, 1, 1, 1, 1, 1};
    std::array<double, kSpeeds> re_cp{1, 1, 1, 1, 1, 1, 1, 1, 1, 1};
    /// Static C_T and C_P at speed n (rev/s) relative to the reference speed.
    void reynoldsFactors(double n, double& f_ct, double& f_cp) const;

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
