#include "fpv/analysis.hpp"

#include <cmath>

namespace fpv {

namespace {

/// Motor speed where motor torque equals prop torque at duty `d` and bus voltage `v`.
double balanceOmega(const DroneParams& p, double d, double v, double rho) {
    const double kv = rpmToRadS(p.motor.kv_rpm_per_v);
    auto net = [&](double w) {
        const double i = (d * v - w / kv) / p.motor.resistance_ohm;
        const double tau = i / kv - p.motor.no_load_current_a / kv;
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

OperatingPoint steadyState(const DroneParams& p, double duty, double soc) {
    const Battery bat(p.battery, soc);
    const double kv = rpmToRadS(p.motor.kv_rpm_per_v);
    double current_total = p.avionics_current_a;
    OperatingPoint op;
    op.duty = duty;
    // Fixed-point iteration on battery sag; converges in a few rounds.
    for (int it = 0; it < 30; ++it) {
        op.bus_v = bat.terminalVoltage(current_total);
        const double w = balanceOmega(p, duty, op.bus_v, kAirDensitySeaLevel);
        const double i_phase = (duty * op.bus_v - w / kv) / p.motor.resistance_ohm;
        op.rpm = radSToRpm(w);
        op.thrust_n = propForces(p.prop, w, 0.0, kAirDensitySeaLevel).thrust_n;
        op.current_a = duty * i_phase;
        current_total = p.avionics_current_a + kMotorCount * op.current_a;
    }
    return op;
}

DerivedStats deriveStats(const DroneParams& p, const ThrottleMap& throttle) {
    DerivedStats s;
    s.all_up_mass_kg = p.totalMass();
    const double weight = s.all_up_mass_kg * kGravity;

    const OperatingPoint full = steadyState(p, 1.0, 1.0);
    s.max_thrust_per_motor_n = full.thrust_n;
    s.max_rpm = full.rpm;
    s.thrust_to_weight = kMotorCount * full.thrust_n / weight;

    // Bisection on duty for hover at half charge.
    double lo = 0.0;
    double hi = 1.0;
    for (int it = 0; it < 60; ++it) {
        const double mid = 0.5 * (lo + hi);
        (kMotorCount * steadyState(p, mid, 0.5).thrust_n < weight ? lo : hi) = mid;
    }
    const OperatingPoint hover = steadyState(p, 0.5 * (lo + hi), 0.5);
    s.hover_throttle = hover.duty;
    s.hover_stick = throttle.stickFor(hover.duty);
    s.hover_rpm = hover.rpm;
    s.hover_current_a = p.avionics_current_a + kMotorCount * hover.current_a;
    s.flight_time_hover_min = 0.8 * p.battery.capacity_mah / 1000.0 / s.hover_current_a * 60.0;
    return s;
}

}  // namespace fpv
