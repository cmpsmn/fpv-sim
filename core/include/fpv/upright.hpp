#pragma once
// Turns a drone that lies on its back (or side) the right way up again, after it has
// rested there disarmed for a while: a convenience of the sim (as in other FPV sims),
// for when crash flip isn't set up or doesn't get it over.

#include "fpv/drone.hpp"

namespace fpv {

class UprightAssist {
public:
    double delay_s = 2.0;      ///< resting tipped over this long, disarmed, then turn over
    double duration_s = 0.5;   ///< the turn itself
    double tipped_cos = -0.34; ///< body up below this (world up component): about 70 deg tilt

    /// Call after each step. Returns true while it turns the drone.
    bool update(Drone& d, bool armed, double dt);
    [[nodiscard]] bool active() const { return t_ >= 0.0; }
    void reset() {
        still_ = 0.0;
        t_ = -1.0;
    }

private:
    double still_ = 0.0;
    double t_ = -1.0;
    Quat from_;
    Vec3 axis_;
    double angle_ = 0.0;
    Vec3 pos_;
};

}  // namespace fpv
