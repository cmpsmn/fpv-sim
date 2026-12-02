#include "fpv/presets.hpp"

namespace fpv {

DroneParams pavo20ProII4S() {
    DroneParams p;
    p.name = "BetaFPV Pavo20 Pro II 4S";

    p.mass_dry_kg = 0.1162;  // BetaFPV spec (Oscar Liang measured 113.3 g)

    // Frame: 93.9 mm diagonal, rotors about 12 mm above the CoM (battery on top lifts the
    // CoM toward the props, so this is small). Estimate.
    p.rotors = quadXLayout(0.0939, 0.012);

    // Inertia with the 70 g pack on top. Estimate from a 100 x 100 x 40 mm mass distribution:
    // motors and ducts at the corners dominate roll and pitch.
    p.inertia_diag = {2.1e-4, 2.0e-4, 3.4e-4};

    // LAVA 1104 5500 KV: 5.3 g, 7.7 A / 123.5 W max (GetFPV). Resistance and no-load
    // current are estimates for a 1104 stator at this KV.
    p.motor.kv_rpm_per_v = 5500.0;
    p.motor.resistance_ohm = 0.42;
    p.motor.no_load_current_a = 0.40;
    p.motor.rotor_inertia = 5.0e-8;
    p.motor.mass_kg = 0.0053;

    p.esc.active_braking = true;  // Bluejay 0.19 default (damped light)

    // Gemfan D2.2 3-blade, 2.2 in x 1.5 in, 0.95 g (BetaFPV). Coefficients are estimates
    // that include the duct's static thrust gain; they put hover near the reviewed 28 %.
    p.prop.diameter_m = 0.05588;
    p.prop.pitch_m = 0.0381;
    p.prop.blades = 3;
    p.prop.mass_kg = 0.00095;
    p.prop.inertia = 2.5e-7;
    p.prop.ct0 = 0.150;
    p.prop.cp0 = 0.085;
    p.prop.j_zero_thrust = 0.75;

    // GNB 4S 650 mAh 120C LiHV, 70 g, XT30 (GetFPV). Resistances are estimates.
    p.battery.cells = 4;
    p.battery.chemistry = Chemistry::LiHV;
    p.battery.capacity_mah = 650.0;
    p.battery.r_cell_ohm = 0.018;
    p.battery.r_wiring_ohm = 0.008;  // XT30 + 18 AWG leads
    p.battery.rc_r_ohm_per_cell = 0.010;
    p.battery.rc_tau_s = 5.0;
    p.battery.mass_kg = 0.070;

    // O4 Air Unit Pro around 4.5 W plus FC and receiver.
    p.avionics_current_a = 0.40;

    // Ducted whoop: large top area, ducts add side area. Estimates.
    p.aero.drag_linear = {0.004, 0.004, 0.006};
    p.aero.drag_quadratic = {0.0030, 0.0030, 0.0080};
    p.aero.rotor_drag_coeff = 2.0e-5;

    // Duct bottoms under each motor and the frame centre, 15 mm below the CoM.
    const double a = 0.0939 / (2.0 * 1.41421356237);
    const double z = 0.015;
    p.contact_points = {Vec3{-a, a, z}, Vec3{a, a, z}, Vec3{-a, -a, z}, Vec3{a, -a, z}, Vec3{0.0, 0.0, z}};
    return p;
}

}  // namespace fpv
