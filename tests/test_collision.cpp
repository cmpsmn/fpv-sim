#include <catch2/catch_approx.hpp>
#include <catch2/catch_test_macros.hpp>

#include <cmath>
#include <memory>

#include "fpv/collision.hpp"
#include "fpv/drone.hpp"
#include "fpv/presets.hpp"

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
    Drone d(pavo20ProII4S(), 0.8);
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

    const DroneParams p = pavo20ProII4S();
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
