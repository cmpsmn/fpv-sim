#pragma once

// Equivalent-circuit battery (requirements P17, P18).
//
//   V_terminal = n * OCV(SoC) - I * (n * R_cell + R_wiring) - V_rc
//   dV_rc/dt   = I / C_rc - V_rc / (R_rc * C_rc)
//
// R_cell gives the instant sag on a punch, the RC pair gives the slower sag and the
// recovery after it, and OCV(SoC) gives the discharge over the flight.
//
// Both resistances rise as the pack empties: R(SoC) = R * (1 + g * (1 - SoC)^2). Logs of
// a 650 mAh 4S LiHV pack show about 15 mOhm per cell full and 35 to 50 mOhm near the
// 3.5 V warning, so the sag grows over the flight (g about 2).

#include <array>

namespace fpv {

enum class Chemistry { LiPo, LiHV, LiIon };

struct BatteryParams {
    int cells = 1;
    Chemistry chemistry = Chemistry::LiPo;
    double capacity_mah = 450.0;
    double r_cell_ohm = 0.020;      ///< internal resistance per cell
    double r_wiring_ohm = 0.005;    ///< leads, connector and PCB traces, whole pack
    double rc_r_ohm_per_cell = 0.008;  ///< polarisation resistance per cell
    double rc_tau_s = 4.0;          ///< polarisation time constant (R_rc * C_rc)
    double r_low_soc_gain = 0.0;    ///< g in R(SoC) = R * (1 + g * (1 - SoC)^2)
    double mass_kg = 0.012;

    /// Pack temperature. Internal resistance falls as the pack warms
    /// (R(T) = R(25 C) * exp(k * (25 - T))), so a cold pack sags more for its first
    /// minute and a pack warmed by a hard flight sags less. One thermal node: I^2 R heats
    /// it, the airflow over the pack cools it.
    bool thermal = true;
    double start_temp_c = 25.0;          ///< pack temperature when plugged in (room temperature)
    double ambient_c = 25.0;             ///< air temperature
    double r_temp_coeff = 0.028;         ///< 1/K, about doubling from 25 C to 0 C
    double reference_temp_c = 25.0;      ///< temperature the resistances are given at
    double specific_heat_j_per_gk = 1.0; ///< LiPo cells about 1 J/(g K)
    double cooling_w_per_k = 0.05;       ///< in flight
};

class Battery {
public:
    explicit Battery(const BatteryParams& p, double soc = 1.0);

    /// Advance by `dt` seconds drawing `current_a` amps (positive = discharge).
    void step(double current_a, double dt);

    /// Terminal voltage if `current_a` were drawn now.
    [[nodiscard]] double terminalVoltage(double current_a) const;
    /// Terminal voltage after `current_a` has been drawn long enough for the polarisation
    /// to settle (steady hover, cruise).
    [[nodiscard]] double steadyVoltage(double current_a) const;
    /// Resistance multiplier at the present state of charge (1 when full).
    [[nodiscard]] double resistanceFactor() const;
    /// Open-circuit voltage of the whole pack at the present state of charge.
    [[nodiscard]] double openCircuitVoltage() const;
    [[nodiscard]] double stateOfCharge() const { return soc_; }
    [[nodiscard]] double consumedMah() const { return consumed_mah_; }
    [[nodiscard]] double temperature() const { return temp_c_; }
    /// Sets the air temperature (and the pack's, for a pack not used yet).
    void setAmbient(double c, bool also_pack) {
        p_.ambient_c = c;
        if (also_pack) {
            p_.start_temp_c = c;
            temp_c_ = c;
        }
    }
    [[nodiscard]] const BatteryParams& params() const { return p_; }

    /// Open-circuit voltage of one cell at state of charge `soc` (0..1).
    static double cellOcv(Chemistry chem, double soc);

private:
    BatteryParams p_;
    double soc_;
    double v_rc_ = 0.0;
    double consumed_mah_ = 0.0;
    double temp_c_ = 25.0;
};

}  // namespace fpv
