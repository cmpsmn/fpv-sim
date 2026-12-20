#include "fpv/collision.hpp"

#include <algorithm>
#include <mutex>

// clang-format off
#include <Jolt/Jolt.h>
// clang-format on
#include <Jolt/Core/Factory.h>
#include <Jolt/Physics/Collision/CastResult.h>
#include <Jolt/Physics/Collision/CollideShape.h>
#include <Jolt/Physics/Collision/CollisionCollectorImpl.h>
#include <Jolt/Physics/Collision/CollisionDispatch.h>
#include <Jolt/Physics/Collision/ContactListener.h>
#include <Jolt/Physics/Collision/ManifoldBetweenTwoFaces.h>
#include <Jolt/Physics/Collision/RayCast.h>
#include <Jolt/Physics/Collision/Shape/BoxShape.h>
#include <Jolt/Physics/Collision/Shape/CylinderShape.h>
#include <Jolt/Physics/Collision/Shape/ConvexHullShape.h>
#include <Jolt/Physics/Collision/Shape/SphereShape.h>
#include <Jolt/Physics/Collision/Shape/TaperedCylinderShape.h>
#include <Jolt/Physics/Collision/Shape/StaticCompoundShape.h>
#include <Jolt/Physics/Collision/Shape/SubShapeID.h>
#include <Jolt/RegisterTypes.h>

namespace fpv {

namespace {

void initJolt() {
    static std::once_flag once;
    std::call_once(once, [] {
        JPH::RegisterDefaultAllocator();
        JPH::Factory::sInstance = new JPH::Factory();
        JPH::RegisterTypes();
    });
}

JPH::Vec3 toJ(const Vec3& v) { return {static_cast<float>(v.x), static_cast<float>(v.y), static_cast<float>(v.z)}; }

JPH::Quat toJ(const Quat& q) {
    return JPH::Quat(static_cast<float>(q.x), static_cast<float>(q.y), static_cast<float>(q.z), static_cast<float>(q.w))
        .Normalized();
}

Vec3 fromJ(JPH::Vec3Arg v) { return {v.GetX(), v.GetY(), v.GetZ()}; }

/// Convex radius small enough for thin parts (gate posts, duct rings).
float convexRadius(const Vec3& half) {
    const double m = std::min({half.x, half.y, half.z});
    return static_cast<float>(std::min(0.005, 0.5 * m));
}

JPH::RefConst<JPH::Shape> buildCompound(JPH::StaticCompoundShapeSettings& settings) {
    const JPH::ShapeSettings::ShapeResult r = settings.Create();
    if (r.HasError()) {
        return nullptr;
    }
    return r.Get();
}

}  // namespace

// ---------------------------------------------------------------- world

struct CollisionWorld::Impl {
    JPH::RefConst<JPH::Shape> shape;  ///< static compound, or null when empty
};

CollisionWorld::CollisionWorld(const std::vector<CollisionBox>& boxes) : impl_(std::make_unique<Impl>()) {
    initJolt();
    if (boxes.empty()) {
        return;
    }
    JPH::StaticCompoundShapeSettings settings;
    // Jolt cylinders run along their y with the top at +y; ours along z, the top at -z (up).
    const JPH::Quat y_to_up = JPH::Quat::sRotation(JPH::Vec3::sAxisX(), -0.5f * JPH::JPH_PI);
    for (const CollisionBox& b : boxes) {
        const Vec3 h{std::max(b.half.x, 1e-3), std::max(b.half.y, 1e-3), std::max(b.half.z, 1e-3)};
        const float rt = static_cast<float>(std::max(b.radius_top, 1e-3));
        const float rb = static_cast<float>(std::max(b.radius_bottom, 1e-3));
        const float hh = static_cast<float>(h.z);
        switch (b.kind) {
        case CollisionBox::Kind::Sphere:
            settings.AddShape(toJ(b.center), JPH::Quat::sIdentity(), new JPH::SphereShape(rt));
            break;
        case CollisionBox::Kind::Hull: {
            JPH::Array<JPH::Vec3> pts;
            pts.reserve(b.points.size());
            for (const Vec3& p : b.points) {
                pts.push_back(toJ(p));
            }
            // Small convex radius: model parts can be thin (chair legs, shelf boards).
            JPH::ConvexHullShapeSettings hs(pts, 0.005f);
            const JPH::ShapeSettings::ShapeResult r = pts.size() >= 4 ? hs.Create() : JPH::ShapeSettings::ShapeResult();
            if (pts.size() >= 4 && !r.HasError()) {
                settings.AddShape(toJ(b.center), toJ(b.rotation), r.Get());
            } else {
                // Flat or degenerate point set: fall back to its box.
                settings.AddShape(toJ(b.center), toJ(b.rotation), new JPH::BoxShape(toJ(h), convexRadius(h)));
            }
            break;
        }
        case CollisionBox::Kind::Cylinder: {
            const float cr = std::min(0.005f, 0.5f * std::min(hh, std::min(rt, rb)));
            const JPH::Quat q = toJ(b.rotation) * y_to_up;
            if (std::fabs(rt - rb) < 1e-3f) {
                settings.AddShape(toJ(b.center), q, new JPH::CylinderShape(hh, rt, cr));
            } else {
                JPH::TaperedCylinderShapeSettings tc(hh, rt, rb, cr);
                const JPH::ShapeSettings::ShapeResult r = tc.Create();
                if (r.HasError()) {
                    settings.AddShape(toJ(b.center), toJ(b.rotation), new JPH::BoxShape(toJ(h), convexRadius(h)));
                } else {
                    settings.AddShape(toJ(b.center), q, r.Get());
                }
            }
            break;
        }
        default:
            settings.AddShape(toJ(b.center), toJ(b.rotation), new JPH::BoxShape(toJ(h), convexRadius(h)));
        }
    }
    impl_->shape = buildCompound(settings);
    box_count_ = impl_->shape ? boxes.size() : 0;
}

CollisionWorld::~CollisionWorld() = default;

bool CollisionWorld::empty() const { return impl_->shape == nullptr; }

bool CollisionWorld::rayCast(const Vec3& origin, const Vec3& dir, double max_dist, double& dist) const {
    if (!impl_->shape) {
        return false;
    }
    // The compound's local frame is offset by its centre of mass.
    const JPH::Vec3 com = impl_->shape->GetCenterOfMass();
    JPH::RayCast ray{toJ(origin) - com, toJ(dir * max_dist)};
    JPH::RayCastResult hit;
    if (!impl_->shape->CastRay(ray, JPH::SubShapeIDCreator(), hit)) {
        return false;
    }
    dist = static_cast<double>(hit.mFraction) * max_dist;
    return true;
}

bool CollisionWorld::rayCast(const Vec3& origin, const Vec3& dir, double max_dist, double& dist, Vec3& normal) const {
    if (!impl_->shape) {
        return false;
    }
    const JPH::Vec3 com = impl_->shape->GetCenterOfMass();
    JPH::RayCast ray{toJ(origin) - com, toJ(dir * max_dist)};
    JPH::RayCastResult hit;
    if (!impl_->shape->CastRay(ray, JPH::SubShapeIDCreator(), hit)) {
        return false;
    }
    dist = static_cast<double>(hit.mFraction) * max_dist;
    const JPH::Vec3 n = impl_->shape->GetSurfaceNormal(hit.mSubShapeID2, ray.GetPointOnRay(hit.mFraction));
    normal = fromJ(n.NormalizedOr(JPH::Vec3::sAxisZ()));
    if (normal.dot(dir) > 0.0) {
        normal = normal * -1.0;  // face the ray
    }
    return true;
}

// ---------------------------------------------------------------- drone

struct DroneCollider::Impl {
    JPH::RefConst<JPH::Shape> shape;
};

DroneCollider::DroneCollider(const std::vector<CollisionPart>& parts) : impl_(std::make_unique<Impl>()) {
    initJolt();
    JPH::StaticCompoundShapeSettings settings;
    // Jolt cylinders run along y; ours along body z.
    const JPH::Quat y_to_z = JPH::Quat::sRotation(JPH::Vec3::sAxisX(), 0.5f * JPH::JPH_PI);
    for (const CollisionPart& p : parts) {
        if (p.kind == CollisionPart::Kind::Cylinder) {
            const float half_h = static_cast<float>(std::max(p.half.z, 1e-3));
            const float radius = static_cast<float>(std::max(p.half.x, 1e-3));
            const float cr = std::min(0.002f, 0.5f * std::min(half_h, radius));
            settings.AddShape(toJ(p.center), y_to_z, new JPH::CylinderShape(half_h, radius, cr));
        } else {
            const Vec3 h{std::max(p.half.x, 1e-3), std::max(p.half.y, 1e-3), std::max(p.half.z, 1e-3)};
            settings.AddShape(toJ(p.center), JPH::Quat::sIdentity(), new JPH::BoxShape(toJ(h), convexRadius(h)));
        }
    }
    if (!parts.empty()) {
        impl_->shape = buildCompound(settings);
    }
}

DroneCollider::~DroneCollider() = default;

void DroneCollider::collide(const CollisionWorld& world, const Vec3& position, const Quat& attitude,
                            std::vector<Contact>& out) const {
    const JPH::Shape* drone = impl_->shape.GetPtr();
    const JPH::Shape* map = world.impl().shape.GetPtr();
    if (drone == nullptr || map == nullptr) {
        return;
    }
    // Shapes are placed by their centre-of-mass transforms.
    const JPH::Quat rot = toJ(attitude);
    const JPH::Mat44 drone_com = JPH::Mat44::sRotationTranslation(rot, toJ(position) + rot * drone->GetCenterOfMass());
    const JPH::Mat44 map_com = JPH::Mat44::sTranslation(map->GetCenterOfMass());

    JPH::CollideShapeSettings settings;
    settings.mMaxSeparationDistance = 0.0f;
    settings.mActiveEdgeMode = JPH::EActiveEdgeMode::CollideWithAll;
    settings.mBackFaceMode = JPH::EBackFaceMode::IgnoreBackFaces;
    settings.mCollectFacesMode = JPH::ECollectFacesMode::CollectFaces;
    JPH::AllHitCollisionCollector<JPH::CollideShapeCollector> hits;
    JPH::CollisionDispatch::sCollideShapeVsShape(drone, map, JPH::Vec3::sOne(), JPH::Vec3::sOne(), drone_com, map_com,
                                                 JPH::SubShapeIDCreator(), JPH::SubShapeIDCreator(), settings, hits);
    hits.Sort();  // by depth, so the order (and the summed forces) do not depend on traversal
    for (const JPH::CollideShapeResult& h : hits.mHits) {
        const float len = h.mPenetrationAxis.Length();
        if (len < 1e-9f || h.mPenetrationDepth <= 0.0f) {
            continue;
        }
        const JPH::Vec3 axis = h.mPenetrationAxis / len;
        // The axis moves the map out of the drone, so the drone goes the other way.
        const Vec3 normal = fromJ(-axis);
        // A face resting on a face has a whole patch in contact, not one point: clip the
        // two faces against each other (up to 4 points, like Jolt's own solver), so the
        // contact torque does not jump around with the deepest point.
        JPH::ContactPoints on1;
        JPH::ContactPoints on2;
        JPH::ManifoldBetweenTwoFaces(h.mContactPointOn1, h.mContactPointOn2, axis, 0.0f, h.mShape1Face, h.mShape2Face,
                                     on1, on2 JPH_IF_DEBUG_RENDERER(, JPH::RVec3::sZero()));
        if (on1.size() > 4) {
            JPH::PruneContactPoints(axis, on1, on2 JPH_IF_DEBUG_RENDERER(, JPH::RVec3::sZero()));
        }
        std::size_t n = 0;
        for (JPH::uint i = 0; i < on1.size(); ++i) {
            n += (on1[i] - on2[i]).Dot(axis) > 0.0f ? 1 : 0;
        }
        if (n == 0) {
            Contact c;
            c.normal = normal;
            c.point = fromJ(0.5f * (h.mContactPointOn1 + h.mContactPointOn2));
            c.depth = h.mPenetrationDepth;
            out.push_back(c);
            continue;
        }
        for (JPH::uint i = 0; i < on1.size(); ++i) {
            const float depth = (on1[i] - on2[i]).Dot(axis);
            if (depth <= 0.0f) {
                continue;
            }
            Contact c;
            c.normal = normal;
            c.point = fromJ(0.5f * (on1[i] + on2[i]));
            c.depth = depth;
            c.weight = 1.0 / static_cast<double>(n);
            out.push_back(c);
        }
    }
}

}  // namespace fpv
