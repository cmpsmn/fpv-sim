#include "fpv/analysis.hpp"

#include <cmath>

namespace fpv {

namespace {

/// Winding current at speed `w` with `volts` applied: resistance plus the reactance that
/// timing advance leaves, as in MotorEsc::step.
double phaseCurrent(const MotorParams& m, double volts, double w) {
    const double xl = m.reactance_share * m.pole_pairs * w * m.inductance_h;
    return (volts - w / rpmToRadS(m.kv_rpm_per_v)) / std::sqrt(m.resistance_ohm * m.resistance_ohm + xl * xl);
}

/// No-load current at speed `w`, as in MotorEsc::noLoadCurrent.
double noLoadCurrent(const MotorParams& m, double w) {
    const double s = clamp(m.no_load_speed_share, 0.0, 1.0);
    return m.no_load_current_a * (1.0 - s + s * w / rpmToRadS(m.kv_rpm_per_v * 10.0));
}

/// Motor speed where motor torque equals prop torque at duty `d` and bus voltage `v`.
double balanceOmega(const DroneParams& p, double d, double v, double rho) {
    const double kv = rpmToRadS(p.motor.kv_rpm_per_v);
    auto net = [&](double w) {
        const double tau = (phaseCurrent(p.motor, d * v, w) - noLoadCurrent(p.motor, w)) / kv;
        return tau - propForces(p.prop, w, 0.0, rho).torque_nm;
    };
    double lo = 0.0;
    double hi = d * v * kv;  // no-load speed bound
    if (hi <= 0.0 || net(1e-3) <= 0.0) {
        return 0.0;
    }
    for (int it = 0; it < 100; ++it) {
        const double mid = 0.5 * (lo + hi);
        (net(mid) > 0.0 ? lo : hi) = mid;
    }
    return 0.5 * (lo + hi);
}

}  // namespace

OperatingPoint steadyState(const DroneParams& p, double duty, double soc, bool settled) {
    const Battery bat(p.battery, soc);
    double current_total = p.avionics_current_a;
    OperatingPoint op;
    op.duty = duty;
    const double d_eff = p.esc.effectiveDuty(duty);
    // Fixed-point iteration on battery sag; converges in a few rounds.
    for (int it = 0; it < 12; ++it) {
        op.bus_v = settled ? bat.steadyVoltage(current_total) : bat.terminalVoltage(current_total);
        const double w = balanceOmega(p, d_eff, op.bus_v, kAirDensitySeaLevel);
        const double i_phase = phaseCurrent(p.motor, d_eff * op.bus_v, w);
        op.rpm = radSToRpm(w);
        op.thrust_n = propForces(p.prop, w, 0.0, kAirDensitySeaLevel).thrust_n;
        op.current_a = d_eff * i_phase;
        current_total = p.avionics_current_a + kMotorCount * op.current_a;
    }
    return op;
}

DerivedStats deriveStats(const DroneParams& p, const ThrottleMap& throttle) {
    DerivedStats s;
    s.all_up_mass_kg = p.totalMass();
    const double weight = s.all_up_mass_kg * kGravity;

    const OperatingPoint full = steadyState(p, 1.0, 1.0, false);  // a punch, before the pack settles
    s.max_thrust_per_motor_n = full.thrust_n;
    s.max_rpm = full.rpm;
    s.thrust_to_weight = kMotorCount * full.thrust_n / weight;

    // Hover at a state of charge: bisection on duty.
    auto hoverAt = [&](double soc) {
        double lo = 0.0;
        double hi = 1.0;
        for (int it = 0; it < 40; ++it) {
            const double mid = 0.5 * (lo + hi);
            (kMotorCount * steadyState(p, mid, soc).thrust_n < weight ? lo : hi) = mid;
        }
        return steadyState(p, 0.5 * (lo + hi), soc);
    };
    const OperatingPoint hover = hoverAt(0.5);
    s.hover_throttle = hover.duty;
    s.hover_stick = throttle.stickFor(hover.duty);
    s.hover_rpm = hover.rpm;
    s.hover_current_a = p.avionics_current_a + kMotorCount * hover.current_a;

    // Hover until the loaded pack reads the low-voltage warning, in 2 % steps of charge.
    const double warn_v = kLowCellVoltage * static_cast<double>(p.battery.cells);
    double minutes = 0.0;
    for (int k = 50; k > 0; --k) {
        const OperatingPoint op = hoverAt((k - 0.5) / 50.0);
        if (op.bus_v < warn_v || op.duty >= 0.999) {
            break;
        }
        const double amps = p.avionics_current_a + kMotorCount * op.current_a;
        minutes += 0.02 * p.battery.capacity_mah / 1000.0 / amps * 60.0;
    }
    s.flight_time_hover_min = minutes;
    return s;
}

}  // namespace fpv
