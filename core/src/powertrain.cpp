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
            // Reynolds number: small props lose thrust and need relatively more torque as
            // they slow down (laminar sections at Re 10k to 50k).
            double f_ct = 1.0;
            double f_cp = 1.0;
            p.table.reynoldsFactors(n, f_ct, f_cp);
            ct *= f_ct;
            cp *= f_cp;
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

double MotorEsc::kvRad() const {
    const double flux = 1.0 + m_.magnet_tempco * (temp_c_ - m_.reference_temp_c);
    return rpmToRadS(m_.kv_rpm_per_v) / std::max(flux, 0.5);
}

double MotorEsc::resistance() const {
    return m_.resistance_ohm * std::max(0.5, 1.0 + m_.copper_tempco * (temp_c_ - m_.reference_temp_c));
}

double MotorEsc::noLoadCurrent(double w) const {
    const double w10 = rpmToRadS(m_.kv_rpm_per_v) * 10.0;
    const double s = clamp(m_.no_load_speed_share, 0.0, 1.0);
    return m_.no_load_current_a * (1.0 - s + s * std::fabs(w) / w10);
}

void MotorEsc::step(double cmd, double v_bus, double load_torque, double dt) {
    // A negative command spins the motor the other way (DShot "spin direction reversed",
    // as in crash flip / turtle mode). The model runs in the commanded direction's frame;
    // a rotor still turning the old way is stopped first, as the ESC brakes it.
    const double dir = cmd < 0.0 ? -1.0 : 1.0;
    duty_ = e_.effectiveDuty(std::fabs(cmd));
    const double kv = kvRad();
    const double r = resistance();
    double wd = dir * w_;
    if (wd < 0.0) {
        wd = 0.0;
    }
    // Winding impedance: resistance plus the part of the reactance timing advance leaves.
    const double xl = m_.reactance_share * m_.pole_pairs * wd * m_.inductance_h;
    const double z = std::sqrt(r * r + xl * xl);
    const double back_emf = wd / kv;
    if (e_.current_limit_a > 0.0 && v_bus > 0.0) {
        duty_ = std::min(duty_, (back_emf + e_.current_limit_a * z) / v_bus);
    }
    double i = (duty_ * v_bus - back_emf) / z;
    if (!e_.active_braking && i < 0.0) {
        i = 0.0;  // freewheeling: no braking current through the low-side switches
    }
    i_ = i;
    const double i0 = wd > 0.0 ? noLoadCurrent(wd) : 0.0;
    const double friction = i0 / kv;
    tau_ = dir * (i / kv - friction);

    // The electrical time constant (L/R, tens of microseconds) is far below the step,
    // so current is quasi-static. The mechanical pole -dt/(J Z Kv^2) is stiff enough at
    // high Kv to matter, so integrate the back-EMF term implicitly for stability.
    // `load_torque` is the aero drag torque's size; it always opposes the rotation.
    const double k_emf = 1.0 / (kv * kv * z);  // d(tau)/dw
    double w = 0.0;
    if (e_.active_braking || i > 0.0) {
        const double drive = duty_ * v_bus / (kv * z) - friction - load_torque;
        w = (wd * j_ + dt * drive) / (j_ + dt * k_emf);
    } else {
        w = wd + dt * (-friction - load_torque) / j_;
    }
    if (w < 0.0) {
        w = 0.0;  // drag and friction stop the rotor, they don't reverse it
    }
    w_ = dir * w;

    // Heat: copper loss plus iron and bearing loss (the no-load torque times speed).
    if (m_.thermal && m_.heat_capacity_j_per_k > 0.0) {
        const double heat = i * i * r + i0 * back_emf;
        const double g = m_.cooling_still_w_per_k + m_.cooling_flow_w_per_k * wd / rpmToRadS(30000.0);
        temp_c_ += dt * (heat - g * (temp_c_ - ambient_c_)) / m_.heat_capacity_j_per_k;
    }
}

}  // namespace fpv
