#pragma once

// ESC, brushless motor and propeller models (requirements P4, P5, P7, P8).
//
// Motor (DC equivalent of a BLDC with sinusoidal-average behaviour):
//   I      = (d * V_bus - w / Kv) / R          current in the winding
//   tau_m  = (I - I0 * sgn(w)) / Kv            shaft torque, Kv in rad/s per volt
//   J dw/dt = tau_m - Q_prop(w, inflow)
// The ESC uses complementary PWM ("damped light", the default on Bluejay and BLHeli_S),
// so when d * V_bus is below the back-EMF the current goes negative and the motor
// brakes actively. That is what makes small quads stop crisply. The bus current is
// d * I, which can also be negative (regeneration).
//
// Prop:
//   T = C_T(J) * rho * n^2 * D^4,  Q = C_P(J) / (2 pi) * rho * n^2 * D^5,  J = V_axial / (n D)
// C_T and C_P fall with advance ratio, so thrust drops in a fast climb and rises when
// descending into clean air. They come from a blade-element table (prop_bem.hpp), or
// from a linear fallback. Below the table (a fast descent at low rpm, or a stopped prop)
// the coefficients grow with J^2, so the disc drags like a plate: thrust goes with V^2
// whatever the rpm. Edgewise flow, vortex ring state and nearby surfaces are in aero.hpp.

#include "fpv/math.hpp"
#include "fpv/prop_bem.hpp"

namespace fpv {

struct MotorParams {
    double kv_rpm_per_v = 5500.0;      ///< at reference_temp_c
    double resistance_ohm = 0.45;      ///< phase-to-phase winding resistance at reference_temp_c
    double no_load_current_a = 0.35;   ///< at 10 V (Kv x 10 V rpm), models iron and bearing losses
    double rotor_inertia = 5.0e-8;     ///< bell + magnets, kg m^2
    double mass_kg = 0.0053;

    /// Speed-dependent losses. Iron losses (eddy currents, hysteresis) grow with speed, bearing
    /// friction hardly does: I0(w) = I0 * (1 - s + s * w / w10), w10 = the no-load speed at 10 V.
    double no_load_speed_share = 0.6;

    /// Winding inductance. At tens of thousands of rpm the electrical frequency (pole pairs x
    /// rotation rate) makes the winding's reactance comparable to its resistance, which caps
    /// current and power at the top end. The ESC's timing advance cancels part of it.
    double inductance_h = 0.0;         ///< phase-to-phase, 0 = ignore
    int pole_pairs = 6;                ///< 12 magnets on a typical small outrunner
    double reactance_share = 0.5;      ///< part of the reactance left after timing advance

    /// Heat. One thermal node per motor: copper and iron losses heat it, the prop's airflow
    /// cools it. Copper resistance rises 0.39 %/K and NdFeB magnet flux falls about 0.12 %/K,
    /// so a hot motor needs more current for the same torque and spins a little faster per volt.
    bool thermal = true;
    double heat_capacity_j_per_k = 2.4;   ///< about 0.45 J/(g K) times the motor mass
    double cooling_still_w_per_k = 0.02;  ///< natural convection, prop stopped
    double cooling_flow_w_per_k = 0.08;   ///< extra cooling at 30k rpm, linear in speed
    double copper_tempco = 0.00393;       ///< 1/K
    double magnet_tempco = -0.0012;       ///< 1/K, flux (so Kt) change
    double reference_temp_c = 25.0;
};

struct EscParams {
    double max_duty = 1.0;
    bool active_braking = true;  ///< complementary PWM ("damped light")
    /// Duty lost to dead time and commutation: the motor sees (command - dead_duty).
    /// Simon's Pavo20 logs need about 0.075 (duty x V of 6.6 to 6.8 V at 26k rpm, where
    /// the motor model alone needs 5.6 V).
    double dead_duty = 0.0;
    /// Most phase current the ESC lets a motor draw, A (0 = no limit). ESC firmware
    /// (Bluejay's rpm-dependent power ramp, AM32's current limit) caps the duty while the
    /// rotor is still slow, so a punch-out doesn't draw a spike limited only by the
    /// winding resistance. A cap on the duty from the rpm needs no memory, so it doesn't
    /// bend the fast PID corrections around hover the way a duty slew limit does.
    double current_limit_a = 12.0;
    /// Most current a braking motor pushes back into the battery, A. On a throttle chop
    /// the braking current mostly circulates in the windings and FETs (heat); the bus
    /// capacitors take the rest, so the pack sees only a small charge current.
    double regen_limit_a = 1.0;
    /// Time from the flight controller's motor command to the motor's duty changing: DShot
    /// frame, ESC processing and the PWM period. Applied by the drone model.
    double command_delay_s = 1.0e-4;
    /// Age of the bidirectional DShot eRPM the flight controller receives.
    double telemetry_delay_s = 2.5e-4;

    /// Duty the motor windings see for a motor command 0..1.
    [[nodiscard]] double effectiveDuty(double cmd) const {
        const double d = (cmd < 0.0 ? 0.0 : cmd > 1.0 ? 1.0 : cmd) * max_duty - dead_duty;
        return d > 0.0 ? d : 0.0;
    }
};

struct PropParams {
    double diameter_m = 0.05588;
    double pitch_m = 0.0381;
    int blades = 3;
    double mass_kg = 0.00095;
    double inertia = 2.5e-7;  ///< kg m^2
    double ct0 = 0.15;        ///< static thrust coefficient (n in rev/s)
    double cp0 = 0.08;        ///< static power coefficient
    /// Advance ratio at which thrust reaches zero. Roughly pitch/diameter for small props.
    double j_zero_thrust = 0.75;
    /// Blade-element coefficients over advance ratio. When valid they replace the linear
    /// ct0/cp0 model above (the model builder always fills it).
    PropTable table;
    /// Multipliers on the table, for fitting to logs (1 = pure blade-element result).
    double ct_scale = 1.0;
    double cp_scale = 1.0;
    /// Static thrust added by a duct around the prop, as a fraction of the prop's own
    /// thrust (lip suction). It fades out linearly by J = duct_gain_fade_j, where the
    /// duct turns into drag. Power is unchanged. The duct's edgewise effects (ram drag,
    /// lip moment, wake) are in aero.hpp.
    double duct_gain = 0.0;
    double duct_gain_fade_j = 0.5;
    /// Blade area / disc area and section lift slope, for the edgewise-flow model.
    double solidity = 0.16;
    double lift_slope = 5.2;
};

struct PropForces {
    double thrust_n = 0.0;  ///< along the rotor axis, positive = lifting
    double torque_nm = 0.0; ///< aerodynamic drag torque, opposes rotation
};

/// Thrust and drag torque of a prop spinning at `w` rad/s with axial inflow `v_axial`
/// (m/s, positive = air arriving from the front of the prop, as in a climb).
PropForces propForces(const PropParams& p, double w, double v_axial, double air_density);

class MotorEsc {
public:
    MotorEsc(const MotorParams& m, const EscParams& e, const PropParams& prop);

    /// Advance the motor by `dt` with throttle command `cmd` (0..1, already mapped by the
    /// firmware) on a bus at `v_bus` volts, with the prop absorbing `load_torque`.
    /// `cmd` 0..1, negative to spin the other way (crash flip); `load_torque` >= 0.
    void step(double cmd, double v_bus, double load_torque, double dt);

    [[nodiscard]] double omega() const { return w_; }           ///< rad/s, < 0 spinning reversed
    [[nodiscard]] double phaseCurrent() const { return i_; }    ///< A in the winding
    [[nodiscard]] double busCurrent() const { return std::max(duty_ * i_, -e_.regen_limit_a); }  ///< A drawn from battery
    [[nodiscard]] double shaftTorque() const { return tau_; }  ///< Nm applied to the rotor
    [[nodiscard]] double totalInertia() const { return j_; }
    [[nodiscard]] const MotorParams& params() const { return m_; }

    /// Sets the rotor speed (rad/s), e.g. to start a log replay at the logged rpm.
    void setOmega(double w) { w_ = w; }
    void setState(double w, double tau) {
        w_ = w;
        tau_ = tau;
    }

    void reset() {
        w_ = 0.0;
        i_ = 0.0;
        tau_ = 0.0;
        duty_ = 0.0;
        temp_c_ = ambient_c_;
    }

    /// Kv in rad/s per volt at the present winding temperature.
    [[nodiscard]] double kvRad() const;
    /// Winding resistance at the present temperature.
    [[nodiscard]] double resistance() const;
    /// No-load current at speed `w` rad/s.
    [[nodiscard]] double noLoadCurrent(double w) const;

    [[nodiscard]] double temperature() const { return temp_c_; }
    /// Air temperature around the motor; also the starting temperature after reset().
    void setAmbient(double c) {
        ambient_c_ = c;
        temp_c_ = c;
    }
    void setTemperature(double c) { temp_c_ = c; }

private:
    MotorParams m_;
    EscParams e_;
    double j_;
    double w_ = 0.0;
    double i_ = 0.0;
    double tau_ = 0.0;
    double duty_ = 0.0;
    double temp_c_ = 25.0;
    double ambient_c_ = 25.0;
};

}  // namespace fpv
