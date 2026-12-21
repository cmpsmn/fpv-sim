#include <catch2/catch_approx.hpp>
#include <catch2/catch_test_macros.hpp>

#include <cmath>
#include <memory>

#include "fpv/collision.hpp"
#include "fpv/drone.hpp"
#include "fpv/presets.hpp"
#include "fpv/upright.hpp"

using Catch::Approx;
using namespace fpv;

namespace {

constexpr double kDt = 1.0 / 8000.0;

/// A 20 x 20 m floor slab with its top at z = 0, plus optional extra boxes.
std::shared_ptr<const CollisionWorld> makeWorld(std::vector<CollisionBox> extra = {}) {
    CollisionBox floor;
    floor.center = {0.0, 0.0, 0.5};
    floor.half = {10.0, 10.0, 0.5};
    extra.push_back(floor);
    return std::make_shared<CollisionWorld>(extra);
}

Drone makeDrone(const std::shared_ptr<const CollisionWorld>& world, const Vec3& pos) {
    Drone d(pavo20ProII4SIdeal(), 0.8);
    RigidState s;
    s.position = pos;
    d.reset(s, 0.8);
    d.environment().world = world;
    d.environment().floor_z = 100.0;  // keep the old floor contact out of the way
    return d;
}

}  // namespace

TEST_CASE("map queries: ray cast and contacts", "[collision]") {
    const auto world = makeWorld();
    REQUIRE(world->boxCount() == 1);
    double dist = 0.0;
    REQUIRE(world->rayCast({0.0, 0.0, -2.0}, {0.0, 0.0, 1.0}, 10.0, dist));
    CHECK(dist == Approx(2.0).margin(0.01));
    CHECK_FALSE(world->rayCast({0.0, 0.0, -2.0}, {0.0, 0.0, -1.0}, 10.0, dist));

    const DroneParams p = pavo20ProII4SIdeal();
    REQUIRE(!p.collision_parts.empty());
    DroneCollider collider(p.collision_parts);
    std::vector<Contact> contacts;
    collider.collide(*world, {0.0, 0.0, -1.0}, {}, contacts);
    CHECK(contacts.empty());
    collider.collide(*world, {0.0, 0.0, 0.0}, {}, contacts);  // CoM on the floor: sunk in
    REQUIRE(!contacts.empty());
    for (const Contact& c : contacts) {
        CHECK(c.normal.z < -0.9);  // pushed up
        CHECK(c.depth > 0.0);
    }
}

TEST_CASE("rests on the floor and bounces with the set restitution", "[collision][drone]") {
    const auto world = makeWorld();
    Drone d = makeDrone(world, {0.0, 0.0, -0.5});
    double v_in = 0.0;
    double max_up = 0.0;
    for (int i = 0; i < 8000 * 2; ++i) {  // 2 s, motors off
        d.step({0.0, 0.0, 0.0, 0.0}, kDt);
        if (d.impacts() == 1 && v_in == 0.0) {
            v_in = d.lastImpactSpeed();
        }
        if (d.impacts() == 1) {  // until the second touchdown
            max_up = std::max(max_up, -d.state().velocity.z);
        }
    }
    // Falling 0.5 m: about 3 m/s at impact, back up at about e times that.
    REQUIRE(d.impacts() >= 1);
    CHECK(v_in > 2.5);
    CHECK(max_up / v_in == Approx(d.params().contact.restitution).margin(0.12));
    // Settled, on the floor and not through it.
    CHECK(d.onGround());
    CHECK(d.state().velocity.norm() < 0.05);
    CHECK(d.state().position.z < 0.0);
    CHECK(d.state().position.z > -0.05);
    CHECK(std::fabs(d.state().attitude.w) > 0.99);  // landed on its ducts, not flipped
    CHECK(d.state().rates.norm() < 0.05);           // and quiet
}

TEST_CASE("glances off a wall and keeps flying", "[collision][drone]") {
    CollisionBox wall;
    wall.center = {2.0, 0.0, -2.0};
    wall.half = {0.05, 5.0, 2.0};
    const auto world = makeWorld({wall});
    Drone d = makeDrone(world, {0.0, 0.0, -1.5});
    // Thrown at the wall at 4 m/s with the attitude held, motors at a fixed duty.
    d.mutableState().velocity = {4.0, 0.0, 0.0};
    double min_x_vel = 4.0;
    for (int i = 0; i < 8000; ++i) {  // 1 s
        RigidState& s = d.mutableState();
        s.attitude = {};
        s.rates = {};
        s.position.z = -1.5;
        s.velocity.z = 0.0;
        d.step({0.3, 0.3, 0.3, 0.3}, kDt);
        min_x_vel = std::min(min_x_vel, d.state().velocity.x);
    }
    CHECK(d.impacts() == 1);
    CHECK(min_x_vel < -0.5);                 // bounced back
    CHECK(d.state().position.x < 2.0 - 0.05);  // never through the wall
    CHECK(d.contacts().empty());             // free again
}

TEST_CASE("collisions are deterministic", "[collision][drone]") {
    CollisionBox block;
    block.center = {0.6, 0.1, -0.3};
    block.half = {0.2, 0.3, 0.3};
    block.rotation = {std::cos(0.2), 0.0, 0.0, std::sin(0.2)};
    const auto world = makeWorld({block});
    auto run = [&]() {
        Drone d = makeDrone(world, {0.0, 0.0, -1.0});
        d.mutableState().velocity = {3.0, 0.5, 1.0};
        d.mutableState().rates = {2.0, -1.0, 0.5};
        for (int i = 0; i < 8000; ++i) {
            d.step({0.2, 0.25, 0.2, 0.3}, kDt);
        }
        return d.state();
    };
    const RigidState a = run();
    const RigidState b = run();
    CHECK(a.position.x == b.position.x);
    CHECK(a.position.y == b.position.y);
    CHECK(a.position.z == b.position.z);
    CHECK(a.attitude.w == b.attitude.w);
    CHECK(a.attitude.x == b.attitude.x);
}

TEST_CASE("a motor commanded reversed spins backwards; drag doesn't reverse it", "[motor]") {
    const DroneParams p = pavo20ProII4SIdeal();
    MotorEsc m(p.motor, p.esc, p.prop);
    for (int i = 0; i < 8000; ++i) {
        m.step(-0.4, 16.0, 0.0, kDt);
    }
    CHECK(m.omega() < -500.0);
    CHECK(m.shaftTorque() < 0.0);
    // Back to normal: it stops first, then runs the right way.
    for (int i = 0; i < 8000; ++i) {
        m.step(0.4, 16.0, 0.0, kDt);
    }
    CHECK(m.omega() > 500.0);
    for (int i = 0; i < 8000 * 3; ++i) {
        m.step(0.0, 16.0, 0.001, kDt);
    }
    CHECK(m.omega() >= 0.0);
}

TEST_CASE("crash flip: reversed motors on one side turn an upside-down drone over", "[collision][drone]") {
    const auto world = makeWorld();
    Drone d = makeDrone(world, {0.0, 0.0, -0.1});
    RigidState s = d.state();
    s.attitude = Quat::fromAxisAngle({1.0, 0.0, 0.0}, kPi);  // on its back
    d.reset(s, 0.8);
    for (int i = 0; i < 8000; ++i) {  // settle
        d.step({0.0, 0.0, 0.0, 0.0}, kDt);
    }
    REQUIRE(d.state().attitude.rotate({0.0, 0.0, -1.0}).z > 0.9);  // body up points down
    // Reversed on the motors of one side (+y body, right), as Betaflight's crash flip does
    // for a roll: they push that side down, which (upside down) levers the drone over.
    std::array<double, kMotorCount> cmd{};
    for (int m = 0; m < kMotorCount; ++m) {
        cmd[static_cast<std::size_t>(m)] = d.params().rotors[static_cast<std::size_t>(m)].position_body.y > 0.0 ? -0.6 : 0.0;
    }
    double min_up = 1.0;
    for (int i = 0; i < 8000 * 2 && d.state().attitude.rotate({0.0, 0.0, -1.0}).z > -0.3; ++i) {
        d.step(cmd, kDt);
        min_up = std::min(min_up, d.state().attitude.rotate({0.0, 0.0, -1.0}).z);
    }
    // Past the tipping point (body up now points above the horizon), the rest is gravity.
    CHECK(d.state().attitude.rotate({0.0, 0.0, -1.0}).z < -0.3);
}

TEST_CASE("upright assist turns a drone resting on its back over, disarmed only", "[collision][drone]") {
    const auto world = makeWorld();
    Drone d = makeDrone(world, {0.0, 0.0, -0.1});
    RigidState s = d.state();
    // On its back, nose towards +y (yaw 90 deg).
    s.attitude = Quat::fromAxisAngle({0.0, 0.0, 1.0}, kPi / 2.0) * Quat::fromAxisAngle({1.0, 0.0, 0.0}, kPi);
    d.reset(s, 0.8);
    UprightAssist assist;
    const std::array<double, kMotorCount> off{};
    // Armed (crash flip pending): left alone.
    for (int i = 0; i < 8000 * 3; ++i) {
        d.step(off, kDt);
        assist.update(d, true, kDt);
    }
    CHECK(-d.state().attitude.rotate({0.0, 0.0, -1.0}).z < -0.9);
    // Disarmed: after the delay it turns over and lands on its feet, heading kept.
    for (int i = 0; i < 8000 * 4; ++i) {
        d.step(off, kDt);
        assist.update(d, false, kDt);
    }
    CHECK(-d.state().attitude.rotate({0.0, 0.0, -1.0}).z > 0.99);
    const Vec3 fwd = d.state().attitude.rotate({1.0, 0.0, 0.0});
    CHECK(std::atan2(fwd.y, fwd.x) == Approx(kPi / 2.0).margin(0.1));
    CHECK(d.state().position.z > -0.05);  // back on the floor, not floating
    CHECK(d.state().velocity.norm() < 0.05);
}

TEST_CASE("Map cylinders, cones and spheres collide as their real shape, not their box") {
    // A cone 2 m tall standing on the floor (top radius 0.1, bottom 0.5) and a 1 m ball.
    fpv::CollisionBox cone;
    cone.center = {0.0, 0.0, -1.0};
    cone.half = {0.5, 0.5, 1.0};
    cone.kind = fpv::CollisionBox::Kind::Cylinder;
    cone.radius_top = 0.1;
    cone.radius_bottom = 0.5;
    fpv::CollisionBox ball;
    ball.center = {0.0, 5.0, -1.0};
    ball.kind = fpv::CollisionBox::Kind::Sphere;
    ball.radius_top = 1.0;
    const fpv::CollisionWorld world({cone, ball});
    double d = 0.0;
    const fpv::Vec3 down{0.0, 0.0, 1.0};
    REQUIRE(world.rayCast({0.0, 0.0, -5.0}, down, 10.0, d));
    CHECK(5.0 - d == Catch::Approx(2.0).margin(0.01));  // the tip is up
    REQUIRE(world.rayCast({0.45, 0.0, -5.0}, down, 10.0, d));
    CHECK(5.0 - d == Catch::Approx(0.25).margin(0.02));  // the slope
    CHECK_FALSE(world.rayCast({0.45, 0.45, -5.0}, down, 10.0, d));  // inside the box, outside the cone
    CHECK_FALSE(world.rayCast({0.8, 5.8, -5.0}, down, 10.0, d));    // inside the box, outside the ball
}

TEST_CASE("Map convex hulls collide as their hull, not their box") {
    // A wedge 1 m long (x), 1 m wide (y): 1 m tall at x = -0.5, 0 m at x = +0.5, on the floor.
    fpv::CollisionBox wedge;
    wedge.center = {0.0, 0.0, -0.5};
    wedge.half = {0.5, 0.5, 0.5};
    wedge.kind = fpv::CollisionBox::Kind::Hull;
    for (const double y : {-0.5, 0.5}) {
        wedge.points.push_back({-0.5, y, 0.5});
        wedge.points.push_back({0.5, y, 0.5});
        wedge.points.push_back({-0.5, y, -0.5});
    }
    const fpv::CollisionWorld world({wedge});
    double d = 0.0;
    const fpv::Vec3 down{0.0, 0.0, 1.0};
    REQUIRE(world.rayCast({-0.4, 0.0, -5.0}, down, 10.0, d));
    CHECK(5.0 - d == Catch::Approx(0.9).margin(0.02));
    REQUIRE(world.rayCast({0.0, 0.0, -5.0}, down, 10.0, d));
    CHECK(5.0 - d == Catch::Approx(0.5).margin(0.02));  // the slope
    REQUIRE(world.rayCast({0.4, 0.0, -5.0}, down, 10.0, d));
    CHECK(5.0 - d == Catch::Approx(0.1).margin(0.02));
}
