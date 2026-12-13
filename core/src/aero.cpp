#include "fpv/aero.hpp"

#include <algorithm>
#include <cmath>

namespace fpv {

namespace {

// Prop coefficients (per n^2 D^4 and n^3 D^5) to rotor coefficients (per A (Omega R)^2
// and A (Omega R)^3).
constexpr double kCtPropToRotor = 4.0 / (kPi * kPi * kPi);
constexpr double kCpPropToRotor = 4.0 / (kPi * kPi * kPi * kPi);

/// Wake factor k in T = k rho A V_res v_i: 2 for an open rotor (far wake at 2 v_i),
/// 1 for a duct that holds the wake at the disc area.
double wakeFactor(bool ducted) { return ducted ? 1.0 : 2.0; }

struct InflowSolution {
    double ct = 0.0;
    double lambda_i = 0.0;
};

/// Uniform-inflow blade element thrust with Glauert's momentum relation:
///   C_T = (sigma a / 2) (theta/3 (1 + 1.5 mu^2) - lambda/2),  lambda = lambda_c + lambda_i
///   lambda_i = C_T / (k sqrt(mu^2 + lambda^2))
InflowSolution solveInflow(double a_coef, double theta, double k, double mu, double lambda_c, double lambda_i0) {
    InflowSolution s;
    double li = lambda_i0;
    for (int it = 0; it < 40; ++it) {
        const double lam = lambda_c + li;
        const double ct = a_coef * (theta / 3.0 * (1.0 + 1.5 * mu * mu) - 0.5 * lam);
        if (ct <= 0.0) {
            return {0.0, 0.0};
        }
        const double li_new = ct / (k * std::sqrt(mu * mu + lam * lam));
        const double next = 0.5 * (li + li_new);
        s = {ct, next};
        if (std::fabs(next - li) < 1e-8) {
            break;
        }
        li = next;
    }
    return s;
}

}  // namespace

double smoothstep(double edge0, double edge1, double x) {
    const double t = clamp((x - edge0) / (edge1 - edge0), 0.0, 1.0);
    return t * t * (3.0 - 2.0 * t);
}

double inducedVelocity(const PropParams& p, bool ducted, double thrust, double air_density) {
    const double r = 0.5 * p.diameter_m;
    const double area = kPi * r * r;
    return std::sqrt(std::max(thrust, 0.0) / (wakeFactor(ducted) * air_density * area));
}

EdgewiseResult edgewiseFlow(const PropParams& p, bool ducted, double omega, double v_axial, double v_inplane) {
    EdgewiseResult out;
    const double r = 0.5 * p.diameter_m;
    const double u_tip = omega * r;
    if (u_tip < 1.0) {
        return out;
    }
    const double k = wakeFactor(ducted);
    const double a_coef = 0.5 * p.solidity * p.lift_slope;
    // Calibrate the effective collective so this simple model has the table's static C_T.
    const double ct_static = std::max(p.ct0 * p.ct_scale * kCtPropToRotor, 1e-5);
    const double li_static = std::sqrt(ct_static / k);
    const double theta = 3.0 * (ct_static / a_coef + 0.5 * li_static);

    const double lambda_c = std::max(v_axial, 0.0) / u_tip;
    const double mu = v_inplane / u_tip;
    const InflowSolution axial = solveInflow(a_coef, theta, k, 0.0, lambda_c, li_static);
    const InflowSolution edge = mu > 1e-6 ? solveInflow(a_coef, theta, k, mu, lambda_c, axial.lambda_i) : axial;
    out.v_induced = edge.lambda_i * u_tip;
    if (axial.ct < 1e-6) {
        return out;  // past zero thrust in a climb: leave the table alone
    }
    out.thrust_ratio = clamp(edge.ct / axial.ct, 0.3, 2.5);

    // Torque: profile part (growing with mu^2) plus induced and climb power, the profile
    // part calibrated so the static point matches the table's C_P.
    const double cp_static = p.cp0 * p.cp_scale * kCpPropToRotor;
    const double profile = std::max(cp_static - li_static * ct_static, 0.2 * cp_static);
    const double cq_axial = profile + (lambda_c + axial.lambda_i) * axial.ct;
    const double cq_edge = profile * (1.0 + 4.6 * mu * mu) + (lambda_c + edge.lambda_i) * edge.ct;
    out.torque_ratio = clamp(cq_edge / cq_axial, 0.3, 3.0);
    return out;
}

double groundEffectGain(const AeroParams& a, double radius, double h) {
    h = std::max(h, 0.05 * radius);
    const double r2 = radius * radius;
    double k = (radius / (4.0 * h)) * (radius / (4.0 * h));
    const double d = a.rotor_spacing_side_m;
    const double b = a.rotor_spacing_diag_m;
    if (d > 0.0 && b > 0.0) {
        const double h2 = 4.0 * h * h;
        k += r2 * h / std::pow(d * d + h2, 1.5) + 0.5 * r2 * h / std::pow(2.0 * d * d + h2, 1.5) +
             2.0 * r2 * h / std::pow(b * b + h2, 1.5) * a.ground_effect_kb;
    }
    const double raw = k < 0.97 ? 1.0 / (1.0 - k) : a.ground_effect_max_gain;
    return std::min(raw, a.ground_effect_max_gain);
}

SurfaceResult surfaceEffect(const AeroParams& a, double radius, const Vec3& rotor_world, const Vec3& axis_world,
                            double thrust, const std::vector<AeroPlane>& planes) {
    SurfaceResult out;
    const double range = a.surface_range_radii * radius;
    for (const AeroPlane& pl : planes) {
        const double dist = (rotor_world - pl.point).dot(pl.normal);
        if (dist <= 0.0 || dist > range || pl.weight <= 0.0) {
            continue;  // behind the surface (inside a wall) or too far to matter
        }
        const double wgt = std::min(pl.weight, 1.0);
        {
            const double p = 1.5 * radius / std::max(dist, 1.5 * radius);
            const double prox = wgt * p * p;
            out.proximity = 1.0 - (1.0 - out.proximity) * (1.0 - prox);
        }
        // c > 0: the thrust axis points away from the surface, so the wake blows onto it
        // (ground). c < 0: the intake faces it (ceiling). |c| small: it is beside the disc.
        const double c = axis_world.dot(pl.normal);
        if (a.ground_effect && c > 0.2) {
            const double h = dist / c;  // along the wake
            const double gain = groundEffectGain(a, radius, h);
            out.thrust_gain *= 1.0 + (gain - 1.0) * smoothstep(0.2, 0.7, c) * wgt;
        }
        if (a.ceiling_effect && c < -0.2) {
            const double h = dist / -c;  // along the intake
            const double kk = a.ceiling_effect_coeff * (radius / h) * (radius / h);
            const double raw = kk < 0.97 ? 1.0 / (1.0 - kk) : a.ceiling_effect_max_gain;
            const double gain = std::min(raw, a.ceiling_effect_max_gain);
            out.thrust_gain *= 1.0 + (gain - 1.0) * smoothstep(0.2, 0.7, -c) * wgt;
        }
        if (a.wall_effect && thrust > 0.0) {
            const double side = std::sqrt(std::max(0.0, 1.0 - c * c));
            const double weight = smoothstep(0.3, 0.8, side) * wgt;
            if (weight > 0.0) {
                const double d = std::max(dist, 0.5 * radius);
                const double pull = a.wall_effect_coeff * thrust * (radius / d) * (radius / d) * weight;
                // Toward the surface, within the rotor plane.
                Vec3 dir = pl.normal - axis_world * c;
                const double len = dir.norm();
                if (len > 1e-6) {
                    out.force_world -= dir * (pull / len);
                }
            }
        }
    }
    out.thrust_gain = clamp(out.thrust_gain, 1.0, 2.0);
    return out;
}

double vortexRingIntensity(const AeroParams& a, double along, double across, double v_ref) {
    if (v_ref < 0.5) {
        return 0.0;
    }
    // Vortex ring state spans descent rates of about 0.3 to 2 induced velocities and is
    // strongest near 1 (Johnson; Shetty and Selig for small props).
    const double r = along / v_ref;
    const double band = smoothstep(0.3, 0.85, r) * (1.0 - smoothstep(1.3, 2.2, r));
    const double x = across / (a.vrs_escape_ratio * v_ref);
    return band * std::exp(-x * x);
}

double RotorWake::update(const AeroParams& a, const Vec3& air_dir_world, double v_induced,
                         const Vec3& v_rotor_air_world, double dt) {
    const double f = std::min(dt / a.wake_tau_s, 1.0);
    wake_ += (air_dir_world * v_induced - wake_) * f;
    const double v_wake = wake_.norm();
    if (v_wake < 0.3) {
        intensity_ = 0.0;
        return intensity_;
    }
    const Vec3 w_hat = wake_ / v_wake;
    const double along = v_rotor_air_world.dot(w_hat);
    const double across = (v_rotor_air_world - w_hat * along).norm();
    intensity_ = vortexRingIntensity(a, along, across, std::max(v_wake, v_induced));
    return intensity_;
}

double RotorWake::noise(const AeroParams& a, std::mt19937& rng, double dt) {
    const double k = dt / a.vrs_noise_tau_s;
    noise_ += -noise_ * k + std::sqrt(2.0 * k) * normal_(rng);
    return noise_;
}

}  // namespace fpv
