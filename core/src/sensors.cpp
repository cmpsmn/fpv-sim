#include "fpv/sensors.hpp"

#include <algorithm>
#include <cmath>

namespace fpv {

void Biquad::setBandPass(double f0, double q, double fs) {
    const double w0 = 2.0 * kPi * f0 / fs;
    const double alpha = std::sin(w0) / (2.0 * q);
    const double c = std::cos(w0);
    const double a0 = 1.0 + alpha;
    b0_ = alpha / a0;
    b1_ = 0.0;
    b2_ = -alpha / a0;
    a1_ = -2.0 * c / a0;
    a2_ = (1.0 - alpha) / a0;
}

double Biquad::apply(double x) {
    const double y = b0_ * x + b1_ * x1_ + b2_ * x2_ - a1_ * y1_ - a2_ * y2_;
    x2_ = x1_;
    x1_ = x;
    y2_ = y1_;
    y1_ = y;
    return y;
}

double Biquad::gain(double f, double fs) const {
    const double w = 2.0 * kPi * f / fs;
    // |B(e^jw)| / |A(e^jw)|
    const double cr = std::cos(w), ci = -std::sin(w), c2r = std::cos(2.0 * w), c2i = -std::sin(2.0 * w);
    const double br = b0_ + b1_ * cr + b2_ * c2r, bi = b1_ * ci + b2_ * c2i;
    const double ar = 1.0 + a1_ * cr + a2_ * c2r, ai = a1_ * ci + a2_ * c2i;
    return std::sqrt((br * br + bi * bi) / (ar * ar + ai * ai));
}

ImuModel::ImuModel(const SensorParams& p) : p_(p) { reset(); }

Vec3 ImuModel::frame(std::array<Biquad, 3>& f, const Vec3& v) const {
    const double k = p_.frame_resonance_gain - 1.0;
    return {v.x + k * f[0].apply(v.x), v.y + k * f[1].apply(v.y), v.z + k * f[2].apply(v.z)};
}

void ImuModel::reset() {
    rng_.seed(p_.seed);
    normal_.reset();
    auto unit = [&]() {
        Vec3 v = gaussVec();
        const double n = v.norm();
        return n > 1e-9 ? v / n : Vec3{0.0, 0.0, 1.0};
    };
    std::uniform_real_distribution<double> angle(0.0, 2.0 * kPi);
    for (std::size_t i = 0; i < 4; ++i) {
        gyro_dir_1x_[i] = unit();
        gyro_dir_blade_[i] = unit();
        accel_dir_1x_[i] = unit();
        accel_dir_blade_[i] = unit();
        phase_[i] = angle(rng_);
        blade_phase_[i] = angle(rng_);
    }
    bias_ = gaussVec() * p_.gyro_bias_turn_on;
    // Static errors: their own generator, so they stay the same for a build whatever else
    // draws from the noise stream.
    static_rng_.seed(p_.seed * 2654435761U + 12345U);
    auto sg = [&]() { return normal_(static_rng_); };
    gyro_scale_ = {1.0 + p_.gyro_scale_error * sg(), 1.0 + p_.gyro_scale_error * sg(), 1.0 + p_.gyro_scale_error * sg()};
    const double mis = p_.misalignment_deg * kPi / 180.0;
    misalign_ = {mis * sg(), mis * sg(), mis * sg()};
    accel_bias_ = {p_.accel_bias * sg(), p_.accel_bias * sg(), p_.accel_bias * sg()};
    v_scale_ = 1.0 + p_.voltage_scale_error * sg();
    a_scale_ = 1.0 + p_.current_scale_error * sg();
    a_offset_ = p_.current_offset_a * sg();
    v_filt_ = -1.0;
    a_filt_ = 0.0;
    normal_.reset();
    for (auto& f : gyro_frame_) {
        f.reset();
    }
    for (auto& f : accel_frame_) {
        f.reset();
    }
    fs_ = 0.0;
}

void ImuModel::sample(const Vec3& gyro_true, const Vec3& accel_true, const std::array<double, 4>& motor_omega,
                      double dt, Vec3& gyro, Vec3& accel) {
    if (!p_.enabled) {
        gyro = gyro_true;
        accel = accel_true;
        return;
    }
    const double fs = 1.0 / dt;
    if (fs != fs_) {
        const double f0 = std::min(p_.frame_resonance_hz, 0.45 * fs);
        for (auto& f : gyro_frame_) {
            f.setBandPass(f0, p_.frame_resonance_q, fs);
        }
        for (auto& f : accel_frame_) {
            f.setBandPass(f0, p_.frame_resonance_q, fs);
        }
        fs_ = fs;
    }

    // Motor harmonics, scaled with rpm^2.
    const double w_ref = rpmToRadS(p_.reference_rpm);
    Vec3 vib_gyro;
    Vec3 vib_accel;
    double mean_load = 0.0;
    for (std::size_t i = 0; i < 4; ++i) {
        const double w = motor_omega[i];
        phase_[i] = std::fmod(phase_[i] + w * dt, 2.0 * kPi);
        blade_phase_[i] = std::fmod(blade_phase_[i] + p_.blades * w * dt, 2.0 * kPi);
        const double load = (w / w_ref) * (w / w_ref);
        mean_load += 0.25 * load;
        const double s = load * vib_scale_[i];
        const double s1 = std::sin(phase_[i]) * s;
        const double sb = std::sin(blade_phase_[i]) * s;
        vib_gyro += gyro_dir_1x_[i] * (p_.gyro_vib_1x * s1) + gyro_dir_blade_[i] * (p_.gyro_vib_blade * sb);
        vib_accel += accel_dir_1x_[i] * (p_.accel_vib_1x * s1) + accel_dir_blade_[i] * (p_.accel_vib_blade * sb);
    }
    // Broadband shake.
    vib_gyro += gaussVec() * (p_.gyro_vib_broadband * mean_load);
    vib_accel += gaussVec() * (p_.accel_vib_broadband * mean_load);

    // Through the frame to the FC.
    const Vec3 g_frame = frame(gyro_frame_, vib_gyro);
    const Vec3 a_frame = frame(accel_frame_, vib_accel);

    // Sensor noise and bias.
    bias_ += gaussVec() * (p_.gyro_bias_walk * std::sqrt(dt));
    const double g_sigma = p_.gyro_noise_density * std::sqrt(0.5 * fs);
    const double a_sigma = p_.accel_noise_density * std::sqrt(0.5 * fs);
    // Mounting misalignment (small rotation) and scale errors.
    const Vec3 g_sensor = gyro_true + misalign_.cross(gyro_true);
    const Vec3 a_sensor = accel_true + misalign_.cross(accel_true);
    gyro = g_sensor.mul(gyro_scale_) + bias_ + g_frame + gaussVec() * g_sigma;
    accel = a_sensor + accel_bias_ + a_frame + gaussVec() * a_sigma;

    auto clip = [](Vec3 v, double r) {
        return Vec3{clamp(v.x, -r, r), clamp(v.y, -r, r), clamp(v.z, -r, r)};
    };
    gyro = clip(gyro, p_.gyro_range);
    accel = clip(accel, p_.accel_range);
}

double ImuModel::batteryVoltage(double v_true, double dt) {
    if (!p_.enabled) {
        return v_true;
    }
    const double v = v_true * v_scale_ + p_.voltage_noise_v * gauss();
    if (v_filt_ < 0.0) {
        v_filt_ = v;
    }
    v_filt_ += (v - v_filt_) * std::min(dt / p_.battery_sense_tau_s, 1.0);
    return v_filt_;
}

double ImuModel::batteryCurrent(double a_true, double dt) {
    if (!p_.enabled) {
        return a_true;
    }
    const double a = a_true * a_scale_ + a_offset_ + p_.current_noise_a * gauss();
    a_filt_ += (a - a_filt_) * std::min(dt / p_.battery_sense_tau_s, 1.0);
    return a_filt_;
}

}  // namespace fpv
