#include "fpv/battery.hpp"

#include <cmath>

#include "fpv/math.hpp"

namespace fpv {

namespace {

// Resting cell voltage vs state of charge, at 0, 5, 10, 20, ..., 90, 100 %.
// Typical published discharge curves; refined later from logs.
constexpr std::array<double, 12> kSocPoints = {0.00, 0.05, 0.10, 0.20, 0.30, 0.40,
                                               0.50, 0.60, 0.70, 0.80, 0.90, 1.00};
constexpr std::array<double, 12> kLiPo = {3.27, 3.61, 3.69, 3.73, 3.77, 3.79,
                                          3.82, 3.87, 3.92, 3.97, 4.06, 4.20};
constexpr std::array<double, 12> kLiHV = {3.30, 3.65, 3.73, 3.78, 3.82, 3.85,
                                          3.89, 3.94, 4.00, 4.07, 4.18, 4.35};
constexpr std::array<double, 12> kLiIon = {2.80, 3.20, 3.35, 3.47, 3.56, 3.63,
                                           3.70, 3.79, 3.88, 3.98, 4.08, 4.20};

double interp(const std::array<double, 12>& table, double soc) {
    soc = clamp(soc, 0.0, 1.0);
    for (std::size_t i = 1; i < kSocPoints.size(); ++i) {
        if (soc <= kSocPoints[i]) {
            const double t = (soc - kSocPoints[i - 1]) / (kSocPoints[i] - kSocPoints[i - 1]);
            return table[i - 1] + t * (table[i] - table[i - 1]);
        }
    }
    return table.back();
}

}  // namespace

Battery::Battery(const BatteryParams& p, double soc) : p_(p), soc_(clamp(soc, 0.0, 1.0)), temp_c_(p.start_temp_c) {}

double Battery::cellOcv(Chemistry chem, double soc) {
    switch (chem) {
        case Chemistry::LiHV:
            return interp(kLiHV, soc);
        case Chemistry::LiIon:
            return interp(kLiIon, soc);
        case Chemistry::LiPo:
        default:
            return interp(kLiPo, soc);
    }
}

double Battery::openCircuitVoltage() const {
    return static_cast<double>(p_.cells) * cellOcv(p_.chemistry, soc_);
}

double Battery::resistanceFactor() const {
    const double empty = 1.0 - soc_;
    double f = 1.0 + p_.r_low_soc_gain * empty * empty;
    if (p_.thermal) {
        f *= clamp(std::exp(p_.r_temp_coeff * (p_.reference_temp_c - temp_c_)), 0.5, 4.0);
    }
    return f;
}

double Battery::terminalVoltage(double current_a) const {
    const double r0 = static_cast<double>(p_.cells) * p_.r_cell_ohm * resistanceFactor() + p_.r_wiring_ohm;
    return openCircuitVoltage() - current_a * r0 - v_rc_;
}

double Battery::steadyVoltage(double current_a) const {
    const double r = static_cast<double>(p_.cells) * (p_.r_cell_ohm + p_.rc_r_ohm_per_cell) * resistanceFactor() +
                     p_.r_wiring_ohm;
    return openCircuitVoltage() - current_a * r;
}

void Battery::step(double current_a, double dt) {
    const double r_rc = static_cast<double>(p_.cells) * p_.rc_r_ohm_per_cell * resistanceFactor();
    // Exact update of the first-order RC branch for a current held constant over dt.
    const double decay = std::exp(-dt / p_.rc_tau_s);
    v_rc_ = v_rc_ * decay + current_a * r_rc * (1.0 - decay);

    const double mah = current_a * dt / 3.6;  // A*s -> mAh
    consumed_mah_ += mah;
    soc_ = clamp(soc_ - mah / p_.capacity_mah, 0.0, 1.0);

    if (p_.thermal && p_.mass_kg > 0.0) {
        const double r0 = static_cast<double>(p_.cells) * p_.r_cell_ohm * resistanceFactor();
        const double heat = current_a * current_a * r0 + current_a * v_rc_;
        const double c = p_.specific_heat_j_per_gk * p_.mass_kg * 1000.0;
        temp_c_ += dt * (heat - p_.cooling_w_per_k * (temp_c_ - p_.ambient_c)) / c;
    }
}

}  // namespace fpv
