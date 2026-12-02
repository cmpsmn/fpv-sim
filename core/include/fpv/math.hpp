#pragma once

// Small double-precision vector and quaternion types for the physics core.
//
// Frames used throughout fpvcore:
//   World: NED (x north, y east, z down), origin on the floor, so z <= 0 is above it.
//   Body:  FRD (x forward, y right, z down), attached to the quad's centre of mass.
// These match what Betaflight SITL expects in its FDM packet, so no conversion is
// needed at the bridge. Rendering converts to the engine's frame.

#include <cmath>

namespace fpv {

struct Vec3 {
    double x = 0.0;
    double y = 0.0;
    double z = 0.0;

    constexpr Vec3() = default;
    constexpr Vec3(double x_, double y_, double z_) : x(x_), y(y_), z(z_) {}

    constexpr Vec3 operator+(const Vec3& o) const { return {x + o.x, y + o.y, z + o.z}; }
    constexpr Vec3 operator-(const Vec3& o) const { return {x - o.x, y - o.y, z - o.z}; }
    constexpr Vec3 operator-() const { return {-x, -y, -z}; }
    constexpr Vec3 operator*(double s) const { return {x * s, y * s, z * s}; }
    constexpr Vec3 operator/(double s) const { return {x / s, y / s, z / s}; }
    constexpr Vec3& operator+=(const Vec3& o) {
        x += o.x;
        y += o.y;
        z += o.z;
        return *this;
    }
    constexpr Vec3& operator-=(const Vec3& o) {
        x -= o.x;
        y -= o.y;
        z -= o.z;
        return *this;
    }
    constexpr Vec3& operator*=(double s) {
        x *= s;
        y *= s;
        z *= s;
        return *this;
    }

    [[nodiscard]] constexpr double dot(const Vec3& o) const { return x * o.x + y * o.y + z * o.z; }
    [[nodiscard]] constexpr Vec3 cross(const Vec3& o) const {
        return {y * o.z - z * o.y, z * o.x - x * o.z, x * o.y - y * o.x};
    }
    [[nodiscard]] constexpr double norm2() const { return dot(*this); }
    [[nodiscard]] double norm() const { return std::sqrt(norm2()); }
    /// Component-wise product.
    [[nodiscard]] constexpr Vec3 mul(const Vec3& o) const { return {x * o.x, y * o.y, z * o.z}; }
};

constexpr Vec3 operator*(double s, const Vec3& v) { return v * s; }

/// Unit quaternion (w, x, y, z) rotating vectors from the body frame to the world frame.
struct Quat {
    double w = 1.0;
    double x = 0.0;
    double y = 0.0;
    double z = 0.0;

    constexpr Quat() = default;
    constexpr Quat(double w_, double x_, double y_, double z_) : w(w_), x(x_), y(y_), z(z_) {}

    constexpr Quat operator*(const Quat& o) const {
        return {w * o.w - x * o.x - y * o.y - z * o.z, w * o.x + x * o.w + y * o.z - z * o.y,
                w * o.y - x * o.z + y * o.w + z * o.x, w * o.z + x * o.y - y * o.x + z * o.w};
    }

    [[nodiscard]] constexpr Quat conj() const { return {w, -x, -y, -z}; }

    [[nodiscard]] Quat normalized() const {
        const double n = std::sqrt(w * w + x * x + y * y + z * z);
        return {w / n, x / n, y / n, z / n};
    }

    /// Rotate a body-frame vector into the world frame.
    [[nodiscard]] constexpr Vec3 rotate(const Vec3& v) const {
        // v' = v + 2w(u x v) + 2u x (u x v), u = (x, y, z)
        const Vec3 u{x, y, z};
        const Vec3 t = u.cross(v) * 2.0;
        return v + t * w + u.cross(t);
    }

    /// Rotate a world-frame vector into the body frame.
    [[nodiscard]] constexpr Vec3 rotateInv(const Vec3& v) const { return conj().rotate(v); }

    /// Quaternion for a rotation of `angle` radians about unit `axis`.
    static Quat fromAxisAngle(const Vec3& axis, double angle) {
        const double h = 0.5 * angle;
        const double s = std::sin(h);
        return {std::cos(h), axis.x * s, axis.y * s, axis.z * s};
    }

    /// Aerospace Z-Y-X Euler angles (roll about x, then pitch about y, then yaw about z).
    static Quat fromEuler(double roll, double pitch, double yaw) {
        return fromAxisAngle({0, 0, 1}, yaw) * fromAxisAngle({0, 1, 0}, pitch) *
               fromAxisAngle({1, 0, 0}, roll);
    }

    /// Advance the attitude by body rate `w_body` (rad/s) over `dt`, exactly for a constant rate.
    [[nodiscard]] Quat integrated(const Vec3& w_body, double dt) const {
        const double rate = w_body.norm();
        if (rate * dt < 1e-12) {
            return *this;
        }
        const Quat dq = fromAxisAngle(w_body / rate, rate * dt);
        return ((*this) * dq).normalized();
    }
};

inline constexpr double kPi = 3.14159265358979323846;
inline constexpr double kGravity = 9.80665;  // m/s^2
inline constexpr double kAirDensitySeaLevel = 1.225;  // kg/m^3

constexpr double rpmToRadS(double rpm) { return rpm * 2.0 * kPi / 60.0; }
constexpr double radSToRpm(double w) { return w * 60.0 / (2.0 * kPi); }
constexpr double clamp(double v, double lo, double hi) { return v < lo ? lo : (v > hi ? hi : v); }

}  // namespace fpv
