#pragma once

// Collisions between the drone and the map (requirement P21), on Jolt Physics.
//
// Jolt is used as a collision query library: each step the drone's compound shape
// (duct rings, frame plate, battery, canopy) is tested against the static map and every
// overlap becomes a contact with a point, a normal and a depth. The drone model turns
// contacts into forces (stiff spring-damper with restitution, Coulomb friction), so the
// rigid body stays in our integrator and the run stays deterministic. The map is one
// static compound with its own bounding volume tree, so a large map costs little.
//
// Jolt's headers stay in collision.cpp.

#include <memory>
#include <vector>

#include "fpv/math.hpp"

namespace fpv {

/// A static box in the map (world NED). `half` is in the box's own axes.
struct CollisionBox {
    /// Box; upright cylinder or cone along the shape's own z (half.z is half its height,
    /// radius_top at -z, the "up" end); sphere of radius_top; convex hull of `points`
    /// (in the shape's own axes, relative to `center`), for furniture models.
    enum class Kind { Box, Cylinder, Sphere, Hull };
    Vec3 center;
    Vec3 half{0.5, 0.5, 0.5};
    Quat rotation;
    Kind kind = Kind::Box;
    double radius_top = 0.0;
    double radius_bottom = 0.0;
    std::vector<Vec3> points;
};

/// A part of the drone's shape, in body FRD relative to the centre of mass.
struct CollisionPart {
    enum class Kind { Box, Cylinder };
    Kind kind = Kind::Box;
    Vec3 center;
    /// Box: half extents. Cylinder (axis along body z): x = radius, z = half height.
    Vec3 half{0.01, 0.01, 0.01};
};

/// One overlap between the drone and the map (world NED).
struct Contact {
    Vec3 point;    ///< on the drone's surface
    Vec3 normal;   ///< unit, the direction that pushes the drone out
    double depth = 0.0;
    /// Share of one overlap: a face-on-face overlap is split over up to 4 points that
    /// together act like one contact.
    double weight = 1.0;
};

class CollisionWorld {
public:
    explicit CollisionWorld(const std::vector<CollisionBox>& boxes);
    ~CollisionWorld();
    CollisionWorld(const CollisionWorld&) = delete;
    CollisionWorld& operator=(const CollisionWorld&) = delete;

    [[nodiscard]] bool empty() const;
    [[nodiscard]] std::size_t boxCount() const { return box_count_; }

    /// First hit of a ray from `origin` along unit `dir` within `max_dist`.
    bool rayCast(const Vec3& origin, const Vec3& dir, double max_dist, double& dist) const;
    /// Same, with the surface normal at the hit (unit, world).
    bool rayCast(const Vec3& origin, const Vec3& dir, double max_dist, double& dist, Vec3& normal) const;

    struct Impl;
    [[nodiscard]] const Impl& impl() const { return *impl_; }

private:
    std::unique_ptr<Impl> impl_;
    std::size_t box_count_ = 0;
};

class DroneCollider {
public:
    explicit DroneCollider(const std::vector<CollisionPart>& parts);
    ~DroneCollider();
    DroneCollider(const DroneCollider&) = delete;
    DroneCollider& operator=(const DroneCollider&) = delete;

    /// Appends the drone's overlaps with `world` at the given pose to `out`.
    void collide(const CollisionWorld& world, const Vec3& position, const Quat& attitude,
                 std::vector<Contact>& out) const;

    struct Impl;

private:
    std::unique_ptr<Impl> impl_;
};

}  // namespace fpv
