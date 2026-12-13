#include <catch2/catch_approx.hpp>
#include <catch2/catch_test_macros.hpp>

#include <cmath>
#include <vector>

#include "fpv/analysis.hpp"
#include "fpv/drone.hpp"
#include "fpv/presets.hpp"
#include "fpv/sensors.hpp"

using Catch::Approx;
using namespace fpv;

namespace {

constexpr double kFs = 8000.0;
constexpr double kDt = 1.0 / kFs;

/// Amplitude of the `f` Hz component of `x` (single-bin DFT).
double toneAmplitude(const std::vector<double>& x, double f) {
    double re = 0.0;
    double im = 0.0;
    for (std::size_t i = 0; i < x.size(); ++i) {
        const double a = 2.0 * kPi * f * static_cast<double>(i) / kFs;
        re += x[i] * std::cos(a);
        im -= x[i] * std::sin(a);
    }
    return 2.0 * std::sqrt(re * re + im * im) / static_cast<double>(x.size());
}

}  // namespace

TEST_CASE("frame resonance band-pass peaks at the mode", "[sensors]") {
    Biquad b;
    b.setBandPass(300.0, 2.5, kFs);
    CHECK(b.gain(1.0, kFs) < 0.01);
    CHECK(b.gain(300.0, kFs) == Approx(1.0).epsilon(1e-3));
    CHECK(b.gain(1500.0, kFs) < 0.2);
}

TEST_CASE("IMU at rest reads bias plus white noise", "[sensors]") {
    SensorParams p;
    ImuModel imu(p);
    const std::array<double, 4> stopped{};
    Vec3 sum;
    Vec3 sum2;
    const int n = 16000;
    Vec3 g;
    Vec3 a;
    for (int i = 0; i < n; ++i) {
        imu.sample({}, {0.0, 0.0, -kGravity}, stopped, kDt, g, a);
        const Vec3 d = g - imu.gyroBias();
        sum += d;
        sum2 += d.mul(d);
    }
    const double sigma = p.gyro_noise_density * std::sqrt(0.5 * kFs);
    CHECK(std::sqrt(sum2.x / n) == Approx(sigma).epsilon(0.05));
    CHECK(std::fabs(sum.x / n) < 4.0 * sigma / std::sqrt(n));
    CHECK(imu.gyroBias().norm() < 6.0 * p.gyro_bias_turn_on);
    CHECK(a.z == Approx(-kGravity).margin(0.3));

    // Same seed, same readings.
    ImuModel again(p);
    Vec3 g2;
    Vec3 a2;
    again.sample({}, {0.0, 0.0, -kGravity}, stopped, kDt, g2, a2);
    ImuModel first(p);
    Vec3 g1;
    Vec3 a1;
    first.sample({}, {0.0, 0.0, -kGravity}, stopped, kDt, g1, a1);
    CHECK(g1.x == g2.x);
}

TEST_CASE("spinning motors put lines at 1x and blade pass in the gyro", "[sensors]") {
    SensorParams p;
    p.gyro_vib_broadband = 0.0;
    p.gyro_noise_density = 0.0;
    p.gyro_bias_turn_on = 0.0;
    p.gyro_bias_walk = 0.0;
    ImuModel imu(p);
    const double rpm = p.reference_rpm;
    const std::array<double, 4> w{rpmToRadS(rpm), rpmToRadS(rpm), rpmToRadS(rpm), rpmToRadS(rpm)};
    std::vector<double> x;
    Vec3 g;
    Vec3 a;
    for (int i = 0; i < 8000; ++i) {
        imu.sample({}, {}, w, kDt, g, a);
        x.push_back(g.x);
    }
    const double f1 = rpm / 60.0;
    const double one = toneAmplitude(x, f1);
    const double blade = toneAmplitude(x, 3.0 * f1);
    const double between = toneAmplitude(x, 2.0 * f1 + 37.0);
    CHECK(one > 0.01);
    CHECK(blade > 0.005);
    CHECK(between < 0.1 * one);

    // Half the rpm: a quarter of the force.
    ImuModel slow(p);
    const std::array<double, 4> w2{w[0] / 2, w[1] / 2, w[2] / 2, w[3] / 2};
    std::vector<double> y;
    for (int i = 0; i < 8000; ++i) {
        slow.sample({}, {}, w2, kDt, g, a);
        y.push_back(g.x);
    }
    // Frame gain differs at the two frequencies; compare against the bare rpm^2 law loosely.
    CHECK(toneAmplitude(y, f1 / 2.0) < 0.5 * one);
}

TEST_CASE("drone sensors: quiet on the floor, shaking in a hover", "[sensors][drone]") {
    const DroneParams p = pavo20ProII4SIdeal();
    REQUIRE(p.sensors.reference_rpm > 15000.0);
    Drone d(p, 0.8);
    RigidState s;
    s.position = {0.0, 0.0, -2.0};
    d.reset(s, 0.8);
    double rest_peak = 0.0;
    for (int i = 0; i < 800; ++i) {
        d.mutableState() = s;
        d.step({0.0, 0.0, 0.0, 0.0}, kDt);
        rest_peak = std::max(rest_peak, std::fabs(d.sensors().gyro.x - 0.0));
    }
    const double duty = deriveStats(p).hover_throttle;
    double hover_peak = 0.0;
    for (int i = 0; i < 8000; ++i) {
        RigidState& st = d.mutableState();
        st.rates = {};
        st.velocity = {};
        st.position = s.position;
        st.attitude = {};
        d.step({duty, duty, duty, duty}, kDt);
        if (i > 4000) {
            hover_peak = std::max(hover_peak, std::fabs(d.sensors().gyro.x));
        }
    }
    CHECK(rest_peak < 0.1);           // bias and noise only
    CHECK(hover_peak > 3.0 * rest_peak);
    CHECK(hover_peak < 2.0);          // shaking, not tumbling (< 115 deg/s)
}
