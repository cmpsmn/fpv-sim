#include "fpv/upright.hpp"

#include <cmath>

namespace fpv {

bool UprightAssist::update(Drone& d, bool armed, double dt) {
    RigidState& s = d.mutableState();
    if (t_ >= 0.0) {
        t_ += dt;
        const double f = clamp(t_ / duration_s, 0.0, 1.0);
        const double e = 0.5 - 0.5 * std::cos(kPi * f);  // ease in and out
        s.attitude = (Quat::fromAxisAngle(axis_, angle_ * e) * from_).normalized();
        s.position = pos_ + Vec3{0.0, 0.0, -0.06 * std::sin(kPi * f)};  // lifted a little (NED)
        s.velocity = {};
        s.rates = {};
        if (f >= 1.0) {
            reset();
        }
        return true;
    }
    // World up is -z (NED); the body's up is its -z axis.
    const double up = -s.attitude.rotate({0.0, 0.0, -1.0}).z;
    const bool resting = !armed && up < tipped_cos && s.velocity.norm() < 0.3 && s.rates.norm() < 1.0;
    still_ = resting ? still_ + dt : 0.0;
    if (still_ < delay_s) {
        return false;
    }
    // Same heading, level: the body's forward axis projected on the ground (or its up
    // axis, for a drone standing on its nose or tail).
    Vec3 fwd = s.attitude.rotate({1.0, 0.0, 0.0});
    if (std::hypot(fwd.x, fwd.y) < 0.2) {
        fwd = s.attitude.rotate({0.0, 0.0, -1.0}) * (fwd.z > 0.0 ? 1.0 : -1.0);
    }
    const Quat target = Quat::fromAxisAngle({0.0, 0.0, 1.0}, std::atan2(fwd.y, fwd.x));
    Quat r = (target * s.attitude.conj()).normalized();
    if (r.w < 0.0) {
        r = {-r.w, -r.x, -r.y, -r.z};
    }
    const double sin_half = std::sqrt(r.x * r.x + r.y * r.y + r.z * r.z);
    angle_ = 2.0 * std::atan2(sin_half, r.w);
    axis_ = sin_half > 1e-9 ? Vec3{r.x, r.y, r.z} / sin_half : Vec3{1.0, 0.0, 0.0};
    from_ = s.attitude;
    pos_ = s.position;
    t_ = 0.0;
    still_ = 0.0;
    return true;
}

}  // namespace fpv
