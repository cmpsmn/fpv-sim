#include "fpv/powertrain.hpp"

#include <cmath>

namespace fpv {

PropForces propForces(const PropParams& p, double w, double v_axial, double air_density) {
    const double n = w / (2.0 * kPi);  // rev/s
    if (n <= 1e-6) {
        return {};
    }
    const double d = p.diameter_m;
    double ct = 0.0;
    double cp = 0.0;
    if (p.table.valid) {
        p.table.lookup(v_axial / (n * d), ct, cp);
    } else {
        // Linear fallback, limited to the range where it is reasonable. Negative J
        // (descending through clean air) raises thrust.
        const double j = clamp(v_axial / (n * d), -0.5 * p.j_zero_thrust, p.j_zero_thrust);
        const double jr = j / p.j_zero_thrust;
        ct = p.ct0 * (1.0 - jr);
        // Power falls more slowly than thrust with advance ratio for small fixed-pitch props.
        cp = p.cp0 * (1.0 - 0.35 * jr - 0.15 * jr * jr);
    }
    ct *= p.ct_scale;
    cp *= p.cp_scale;
    if (p.duct_gain > 0.0) {
        const double j = v_axial / (n * d);
        ct *= 1.0 + p.duct_gain * clamp(1.0 - j / p.duct_gain_fade_j, 0.0, 1.0);
    }
    const double n2 = n * n;
    const double d4 = d * d * d * d;
    PropForces f;
    f.thrust_n = ct * air_density * n2 * d4;
    f.torque_nm = cp / (2.0 * kPi) * air_density * n2 * d4 * d;
    return f;
}

MotorEsc::MotorEsc(const MotorParams& m, const EscParams& e, const PropParams& prop)
    : m_(m), e_(e), j_(m.rotor_inertia + prop.inertia) {}

void MotorEsc::step(double cmd, double v_bus, double load_torque, double dt) {
    duty_ = clamp(cmd, 0.0, 1.0) * e_.max_duty;
    const double kv = kvRad();
    const double back_emf = w_ / kv;
    double i = (duty_ * v_bus - back_emf) / m_.resistance_ohm;
    if (!e_.active_braking && i < 0.0) {
        i = 0.0;  // freewheeling: no braking current through the low-side switches
    }
    i_ = i;
    const double friction = (w_ > 0.0 ? m_.no_load_current_a : 0.0) / kv;
    tau_ = i / kv - friction;

    // The electrical time constant (L/R, tens of microseconds) is far below the step,
    // so current is quasi-static. The mechanical pole -dt/(J R Kv^2) is stiff enough at
    // high Kv to matter, so integrate the back-EMF term implicitly for stability.
    const double k_emf = 1.0 / (kv * kv * m_.resistance_ohm);  // d(tau)/dw
    double w = 0.0;
    if (e_.active_braking || i > 0.0) {
        const double drive = duty_ * v_bus / (kv * m_.resistance_ohm) - friction - load_torque;
        w = (w_ * j_ + dt * drive) / (j_ + dt * k_emf);
    } else {
        w = w_ + dt * (-friction - load_torque) / j_;
    }
    if (w < 0.0) {
        w = 0.0;  // no reversing in normal flight; 3D and turtle mode come later
    }
    w_ = w;
}

}  // namespace fpv
