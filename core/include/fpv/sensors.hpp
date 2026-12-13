#pragma once

// IMU model: what the flight controller's gyro and accelerometer read (requirement P18).
//
// reading = true value + turn-on bias + bias random walk + white noise + vibration, clipped
// to the sensor's range. Vibration is what makes filtering matter:
//
//  * Motor harmonics. Each motor shakes the frame at its rotation rate (prop and bell
//    imbalance, 1x) and at the blade-pass rate (3x for a tri-blade). Forces scale with
//    rpm^2, so the amplitude goes as (rpm / reference rpm)^2. Each motor has its own phase
//    and direction, so four slightly different speeds beat like in a real log. Betaflight's
//    RPM filter removes exactly these lines, using the RPM it receives over DShot.
//  * Broadband shake from the props and air, scaled the same way.
//  * Frame resonance. All vibration reaches the FC through the frame: passed through as
//    is, plus a resonant boost around the frame's mode (gain 1 away from it, `gain` at it).
//
// Vibration only affects the sensors, not the rigid body: the motions involved are
// microns. Amplitudes are estimates until fitted to gyro spectra from logs (M1.6).

#include <array>
#include <cstdint>
#include <random>

#include "fpv/math.hpp"

namespace fpv {

struct SensorParams {
    bool enabled = true;
    double gyro_noise_density = 5.0e-5;    ///< rad/s per sqrt(Hz) (about 0.003 deg/s/sqrt(Hz), ICM-42688 class)
    double accel_noise_density = 7.0e-4;   ///< m/s^2 per sqrt(Hz) (about 70 ug/sqrt(Hz))
    double gyro_bias_turn_on = 0.0087;     ///< rad/s standard deviation per axis (0.5 deg/s), calibrated out at boot
    double gyro_bias_walk = 2.0e-4;        ///< rad/s per sqrt(s)
    double gyro_range = 2000.0 * kPi / 180.0;  ///< rad/s
    double accel_range = 16.0 * kGravity;      ///< m/s^2

    double reference_rpm = 27000.0;        ///< rpm at which the vibration amplitudes below apply (hover)
    double gyro_vib_1x = 0.10;             ///< rad/s amplitude per motor at 1x (about 6 deg/s)
    double gyro_vib_blade = 0.07;          ///< rad/s per motor at the blade-pass rate
    double accel_vib_1x = 3.0;             ///< m/s^2 per motor at 1x
    double accel_vib_blade = 2.0;          ///< m/s^2 per motor at the blade-pass rate
    double gyro_vib_broadband = 0.05;      ///< rad/s rms, all motors together
    double accel_vib_broadband = 1.5;      ///< m/s^2 rms
    double frame_resonance_hz = 320.0;
    double frame_resonance_q = 2.5;
    double frame_resonance_gain = 3.0;
    int blades = 3;

    /// Static errors of a real board, drawn once per build from the seed (standard deviations).
    double gyro_scale_error = 0.005;       ///< per axis, relative
    double misalignment_deg = 0.7;         ///< IMU mounting, per axis
    double accel_bias = 0.05;              ///< m/s^2 per axis (about 5 mg): what is left after the usual calibration
    /// Battery sensing as the FC sees it: divider and shunt tolerances, offset and ADC noise.
    double voltage_scale_error = 0.01;
    double voltage_noise_v = 0.01;
    double current_scale_error = 0.03;
    double current_offset_a = 0.08;
    double current_noise_a = 0.05;
    double battery_sense_tau_s = 0.002;    ///< ADC input filter

    uint32_t seed = 7;
};

/// Biquad (RBJ cookbook) for one channel.
class Biquad {
public:
    /// Band-pass with 0 dB peak gain at f0.
    void setBandPass(double f0, double q, double fs);
    double apply(double x);
    void reset() { x1_ = x2_ = y1_ = y2_ = 0.0; }
    /// Gain at `f` Hz (for tests).
    [[nodiscard]] double gain(double f, double fs) const;

private:
    double b0_ = 1.0, b1_ = 0.0, b2_ = 0.0, a1_ = 0.0, a2_ = 0.0;
    double x1_ = 0.0, x2_ = 0.0, y1_ = 0.0, y2_ = 0.0;
};

class ImuModel {
public:
    explicit ImuModel(const SensorParams& p = {});

    void reset();

    /// `gyro_true` rad/s and `accel_true` specific force m/s^2, both body FRD; `motor_omega`
    /// rad/s per motor. Writes the readings.
    void sample(const Vec3& gyro_true, const Vec3& accel_true, const std::array<double, 4>& motor_omega, double dt,
                Vec3& gyro, Vec3& accel);

    [[nodiscard]] const Vec3& gyroBias() const { return bias_; }

    /// Per-motor vibration multiplier (prop and bell imbalance, a damaged prop).
    void setMotorVibrationScale(int i, double s) { vib_scale_[static_cast<std::size_t>(i) & 3U] = s; }
    /// Battery voltage and current as the FC's ADC reads them.
    double batteryVoltage(double v_true, double dt);
    double batteryCurrent(double a_true, double dt);
    [[nodiscard]] const SensorParams& params() const { return p_; }

private:
    double gauss() { return normal_(rng_); }
    Vec3 gaussVec() { return {gauss(), gauss(), gauss()}; }

    SensorParams p_;
    std::mt19937 rng_;
    std::normal_distribution<double> normal_{0.0, 1.0};
    Vec3 bias_;
    std::array<double, 4> phase_{};
    std::array<double, 4> blade_phase_{};
    // Fixed per-motor directions of the shake (unit vectors), from the seed.
    std::array<Vec3, 4> gyro_dir_1x_{}, gyro_dir_blade_{}, accel_dir_1x_{}, accel_dir_blade_{};
    Vec3 frame(std::array<Biquad, 3>& f, const Vec3& v) const;

    std::array<Biquad, 3> gyro_frame_{}, accel_frame_{};
    double fs_ = 0.0;
    std::array<double, 4> vib_scale_{1.0, 1.0, 1.0, 1.0};
    Vec3 gyro_scale_{1.0, 1.0, 1.0};
    Vec3 misalign_;  ///< small rotation (rad) from body to sensor axes
    Vec3 accel_bias_;
    double v_scale_ = 1.0, a_scale_ = 1.0, a_offset_ = 0.0;
    double v_filt_ = -1.0, a_filt_ = 0.0;
    std::mt19937 static_rng_;
};

}  // namespace fpv
