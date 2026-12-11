#include "fpv/powertrain.hpp"

#include <algorithm>
#include <cmath>

namespace fpv {

PropForces propForces(const PropParams& p, double w, double v_axial, double air_density) {
    const double n = w / (2.0 * kPi);  // rev/s
    const double d = p.diameter_m;
    // Coefficients times n^2, so a stopped prop in a descent still gets its plate drag.
    double ct_n2 = 0.0;
    double cp_n2 = 0.0;
    double j = 0.0;
    if (p.table.valid && v_axial < 0.0 && -v_axial > -PropTable::kJMin * n * d) {
        // Beyond the table in a descent: C_T and C_P grow as J^2 from the last point.
        const double jmin2 = PropTable::kJMin * PropTable::kJMin;
        const double vd2 = (v_axial / d) * (v_axial / d);  // J^2 n^2
        ct_n2 = p.table.ct[0] / jmin2 * vd2;
        cp_n2 = n > 1e-3 ? p.table.cp[0] / jmin2 * vd2 : 0.0;  // no torque on a stopped prop
        j = PropTable::kJMin;
    } else {
        if (n <= 1e-6) {
            return {};
        }
        j = v_axial / (n * d);
        double ct = 0.0;
        double cp = 0.0;
        if (p.table.valid) {
            p.table.lookup(j, ct, cp);
        } else {
            // Linear fallback, limited to the range where it is reasonable. Negative J
            // (descending through clean air) raises thrust.
            const double jl = clamp(j, -0.5 * p.j_zero_thrust, p.j_zero_thrust);
            const double jr = jl / p.j_zero_thrust;
            ct = p.ct0 * (1.0 - jr);
            // Power falls more slowly than thrust with advance ratio for small fixed-pitch props.
            cp = p.cp0 * (1.0 - 0.35 * jr - 0.15 * jr * jr);
        }
        ct_n2 = ct * n * n;
        cp_n2 = cp * n * n;
    }
    ct_n2 *= p.ct_scale;
    cp_n2 *= p.cp_scale;
    if (p.duct_gain > 0.0) {
        ct_n2 *= 1.0 + p.duct_gain * clamp(1.0 - j / p.duct_gain_fade_j, 0.0, 1.0);
    }
    const double d4 = d * d * d * d;
    PropForces f;
    f.thrust_n = ct_n2 * air_density * d4;
    f.torque_nm = cp_n2 / (2.0 * kPi) * air_density * d4 * d;
    return f;
}

MotorEsc::MotorEsc(const MotorParams& m, const EscParams& e, const PropParams& prop)
    : m_(m), e_(e), j_(m.rotor_inertia + prop.inertia) {}

void MotorEsc::step(double cmd, double v_bus, double load_torque, double dt) {
    // A negative command spins the motor the other way (DShot "spin direction reversed",
    // as in crash flip / turtle mode). The model runs in the commanded direction's frame;
    // a rotor still turning the old way is stopped first, as the ESC brakes it.
    const double dir = cmd < 0.0 ? -1.0 : 1.0;
    // A reversed command first brakes the rotor (below); the ramp restarts from zero.
    const double target = e_.effectiveDuty(std::fabs(cmd));
    const double from = dir * w_ < 0.0 ? 0.0 : duty_;
    duty_ = e_.duty_rise_per_s > 0.0 ? std::min(target, from + e_.duty_rise_per_s * dt) : target;
    const double kv = kvRad();
    double wd = dir * w_;
    if (wd < 0.0) {
        wd = 0.0;
    }
    const double back_emf = wd / kv;
    double i = (duty_ * v_bus - back_emf) / m_.resistance_ohm;
    if (!e_.active_braking && i < 0.0) {
        i = 0.0;  // freewheeling: no braking current through the low-side switches
    }
    i_ = i;
    const double friction = (wd > 0.0 ? m_.no_load_current_a : 0.0) / kv;
    tau_ = dir * (i / kv - friction);

    // The electrical time constant (L/R, tens of microseconds) is far below the step,
    // so current is quasi-static. The mechanical pole -dt/(J R Kv^2) is stiff enough at
    // high Kv to matter, so integrate the back-EMF term implicitly for stability.
    // `load_torque` is the aero drag torque's size; it always opposes the rotation.
    const double k_emf = 1.0 / (kv * kv * m_.resistance_ohm);  // d(tau)/dw
    double w = 0.0;
    if (e_.active_braking || i > 0.0) {
        const double drive = duty_ * v_bus / (kv * m_.resistance_ohm) - friction - load_torque;
        w = (wd * j_ + dt * drive) / (j_ + dt * k_emf);
    } else {
        w = wd + dt * (-friction - load_torque) / j_;
    }
    if (w < 0.0) {
        w = 0.0;  // drag and friction stop the rotor, they don't reverse it
    }
    w_ = dir * w;
}

}  // namespace fpv
