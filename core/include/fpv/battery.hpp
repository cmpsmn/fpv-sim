#pragma once

// Equivalent-circuit battery (requirements P17, P18).
//
//   V_terminal = n * OCV(SoC) - I * (n * R_cell + R_wiring) - V_rc
//   dV_rc/dt   = I / C_rc - V_rc / (R_rc * C_rc)
//
// R_cell gives the instant sag on a punch, the RC pair gives the slower sag and the
// recovery after it, and OCV(SoC) gives the discharge over the flight.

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
    double mass_kg = 0.012;
};

class Battery {
public:
    explicit Battery(const BatteryParams& p, double soc = 1.0);

    /// Advance by `dt` seconds drawing `current_a` amps (positive = discharge).
    void step(double current_a, double dt);

    /// Terminal voltage if `current_a` were drawn now.
    [[nodiscard]] double terminalVoltage(double current_a) const;
    /// Open-circuit voltage of the whole pack at the present state of charge.
    [[nodiscard]] double openCircuitVoltage() const;
    [[nodiscard]] double stateOfCharge() const { return soc_; }
    [[nodiscard]] double consumedMah() const { return consumed_mah_; }
    [[nodiscard]] const BatteryParams& params() const { return p_; }

    /// Open-circuit voltage of one cell at state of charge `soc` (0..1).
    static double cellOcv(Chemistry chem, double soc);

private:
    BatteryParams p_;
    double soc_;
    double v_rc_ = 0.0;
    double consumed_mah_ = 0.0;
};

}  // namespace fpv
