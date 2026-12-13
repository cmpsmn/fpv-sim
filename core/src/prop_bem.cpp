#include "fpv/prop_bem.hpp"

#include <cmath>

#include "fpv/math.hpp"

namespace fpv {

namespace {

constexpr int kElements = 40;

double liftCoefficient(const AirfoilParams& af, double alpha) {
    const double a0 = af.zero_lift_deg * kPi / 180.0;
    const double cl = af.lift_slope * (alpha - a0);
    if (cl > af.cl_max || cl < af.cl_min) {
        // Past stall: lift falls off gradually (low Reynolds sections stall softly) toward
        // flat-plate lift, never above the attached-flow peak.
        const double flat = 2.0 * std::sin(alpha) * std::cos(alpha) * 0.9;
        if (cl > 0.0) {
            const double alpha_stall = af.cl_max / af.lift_slope + a0;
            return std::max(flat, af.cl_max - 0.8 * (alpha - alpha_stall));
        }
        const double alpha_stall = af.cl_min / af.lift_slope + a0;
        return std::min(flat, af.cl_min - 0.8 * (alpha - alpha_stall));
    }
    return cl;
}

double reynoldsDragFactor(const AirfoilParams& af, double re) {
    if (af.re_exponent <= 0.0 || af.re_ref <= 0.0 || re <= 0.0) {
        return 1.0;
    }
    return clamp(std::pow(af.re_ref / re, af.re_exponent), 0.6, 3.0);
}

double dragCoefficient(const AirfoilParams& af, double alpha, double cl, double re) {
    const double a0 = af.zero_lift_deg * kPi / 180.0;
    const double raw = af.lift_slope * (alpha - a0);
    const double attached =
        af.cd0 * reynoldsDragFactor(af, re) + af.cd_k * (cl - af.cl_min_drag) * (cl - af.cl_min_drag);
    if (raw > af.cl_max || raw < af.cl_min) {
        const double s = std::sin(alpha);
        return std::max(attached, af.cd_stall * s * s + af.cd0);
    }
    return attached;
}

struct Element {
    double r, dr, chord, theta;
};

/// Blade-element thrust and torque of one annulus for a given induced velocity.
void elementLoads(const BladeGeometry& g, const AirfoilParams& af, const Element& e, double omega, double v_axial,
                  double vi, double rho, double& dt, double& dq, double& phi_out) {
    const double vt = omega * e.r;
    const double va = v_axial + vi;
    const double phi = std::atan2(va, vt);
    const double alpha = e.theta - phi;
    const double cl = liftCoefficient(af, alpha);
    const double w = std::sqrt(va * va + vt * vt);
    const double cd = dragCoefficient(af, alpha, cl, w * e.chord / af.kinematic_viscosity);
    const double q = 0.5 * rho * w * w * e.chord * e.dr;
    const double lift = q * cl;
    const double drag = q * cd;
    const double c = std::cos(phi);
    const double s = std::sin(phi);
    dt = g.blades * (lift * c - drag * s);
    dq = g.blades * e.r * (lift * s + drag * c);
    phi_out = phi;
}

double prandtl(const BladeGeometry& g, double r, double phi) {
    const double big_r = 0.5 * g.diameter_m;
    const double sphi = std::max(std::fabs(std::sin(phi)), 1e-4);
    const double f_tip = 0.5 * g.blades * (big_r - r) / (r * sphi);
    const double f_hub = 0.5 * g.blades * (r - g.hub_ratio * big_r) / (g.hub_ratio * big_r * sphi);
    const double ft = 2.0 / kPi * std::acos(std::exp(-std::max(f_tip, 0.0)));
    const double fh = 2.0 / kPi * std::acos(std::exp(-std::max(f_hub, 0.0)));
    return std::max(ft * fh, 1e-3);
}

}  // namespace

void bemPoint(const BladeGeometry& g, const AirfoilParams& af, double omega, double v_axial, double rho,
              double& thrust, double& torque) {
    thrust = 0.0;
    torque = 0.0;
    const double big_r = 0.5 * g.diameter_m;
    const double r0 = g.hub_ratio * big_r;
    const double dr = (big_r - r0) / kElements;
    for (int k = 0; k < kElements; ++k) {
        Element e{};
        e.r = r0 + (k + 0.5) * dr;
        e.dr = dr;
        const double x = (e.r - r0) / (big_r - r0);
        e.chord = big_r * (g.chord_root + (g.chord_tip - g.chord_root) * x);
        e.theta = std::atan2(g.pitch_m, 2.0 * kPi * e.r);

        // Bisection on the induced velocity: blade-element thrust minus momentum thrust is
        // positive at v_i = 0 for a lifting section and negative for large v_i.
        auto residual = [&](double vi, double& dt, double& dq) {
            double phi = 0.0;
            elementLoads(g, af, e, omega, v_axial, vi, rho, dt, dq, phi);
            const double f = prandtl(g, e.r, phi);
            const double mom = 4.0 * kPi * e.r * rho * f * std::fabs(v_axial + vi) * vi * e.dr;
            return dt - mom;
        };
        double dt = 0.0;
        double dq = 0.0;
        double lo = 0.0;
        double hi = 2.0 * omega * e.r + std::fabs(v_axial);
        if (residual(lo, dt, dq) <= 0.0) {
            // Section not lifting at this inflow (windmilling tip at high J): no induction.
            residual(0.0, dt, dq);
        } else {
            for (int it = 0; it < 60; ++it) {
                const double mid = 0.5 * (lo + hi);
                (residual(mid, dt, dq) > 0.0 ? lo : hi) = mid;
            }
            residual(0.5 * (lo + hi), dt, dq);
        }
        thrust += dt;
        torque += dq;
    }
}

PropTable buildPropTable(const BladeGeometry& g, const AirfoilParams& af) {
    PropTable t;
    const double rho = kAirDensitySeaLevel;
    const double n = 500.0;  // rev/s; coefficients are scale-free when Reynolds effects are ignored
    const double omega = 2.0 * kPi * n;
    const double d = g.diameter_m;
    const double n2d4 = rho * n * n * d * d * d * d;
    for (int i = 0; i < PropTable::kPoints; ++i) {
        const double j = PropTable::kJMin + i * PropTable::kJStep;
        double thrust = 0.0;
        double torque = 0.0;
        bemPoint(g, af, omega, j * n * d, rho, thrust, torque);
        t.ct[static_cast<std::size_t>(i)] = thrust / n2d4;
        t.cp[static_cast<std::size_t>(i)] = 2.0 * kPi * torque / (n2d4 * d);
    }
    t.valid = true;
    t.ref_speed = n;

    // Reynolds factors: static thrust and torque over speed, relative to the reference.
    double t_ref = 0.0;
    double q_ref = 0.0;
    bemPoint(g, af, omega, 0.0, rho, t_ref, q_ref);
    for (int k = 0; k < PropTable::kSpeeds; ++k) {
        const double nk = PropTable::kSpeedGrid[static_cast<std::size_t>(k)];
        double tk = 0.0;
        double qk = 0.0;
        bemPoint(g, af, 2.0 * kPi * nk, 0.0, rho, tk, qk);
        const double s2 = (n / nk) * (n / nk);  // coefficients scale out n^2
        t.re_ct[static_cast<std::size_t>(k)] = t_ref > 0.0 ? tk * s2 / t_ref : 1.0;
        t.re_cp[static_cast<std::size_t>(k)] = q_ref > 0.0 ? qk * s2 / q_ref : 1.0;
    }
    return t;
}

void PropTable::reynoldsFactors(double n, double& f_ct, double& f_cp) const {
    const auto& g = kSpeedGrid;
    if (n <= g.front()) {
        f_ct = re_ct.front();
        f_cp = re_cp.front();
        return;
    }
    if (n >= g.back()) {
        f_ct = re_ct.back();
        f_cp = re_cp.back();
        return;
    }
    std::size_t i = 1;
    while (g[i] < n) {
        ++i;
    }
    const double f = (n - g[i - 1]) / (g[i] - g[i - 1]);
    f_ct = re_ct[i - 1] + f * (re_ct[i] - re_ct[i - 1]);
    f_cp = re_cp[i - 1] + f * (re_cp[i] - re_cp[i - 1]);
}

double PropTable::interp(const std::array<double, kPoints>& a, double j) {
    const double x = (clamp(j, kJMin, kJMin + (kPoints - 1) * kJStep) - kJMin) / kJStep;
    const int i = std::min(static_cast<int>(x), kPoints - 2);
    const double f = x - i;
    const auto u = static_cast<std::size_t>(i);
    return a[u] + f * (a[u + 1] - a[u]);
}

void PropTable::lookup(double j, double& ct_out, double& cp_out) const {
    ct_out = interp(ct, j);
    cp_out = interp(cp, j);
}

double PropTable::jZeroThrust() const {
    for (int i = 1; i < kPoints; ++i) {
        const auto u = static_cast<std::size_t>(i);
        if (ct[u] <= 0.0 && ct[u - 1] > 0.0) {
            const double j0 = kJMin + (i - 1) * kJStep;
            return j0 + kJStep * ct[u - 1] / (ct[u - 1] - ct[u]);
        }
    }
    return kJMin + (kPoints - 1) * kJStep;
}

}  // namespace fpv
