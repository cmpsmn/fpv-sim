#include "fpv/sitl/runner.hpp"

#include <algorithm>
#include <cmath>
#include <chrono>

#ifdef _WIN32
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#include <timeapi.h>
#endif

namespace fpv::sitl {

namespace {

using Clock = std::chrono::steady_clock;

/// Windows sleeps in steps of the system timer (15.6 ms by default), which would make the
/// sim publish its state only about 64 times a second and the picture judder. Ask for
/// 1 ms while the sim thread runs.
struct FineTimer {
    FineTimer() {
#ifdef _WIN32
        ::timeBeginPeriod(1);
#endif
    }
    ~FineTimer() {
#ifdef _WIN32
        ::timeEndPeriod(1);
#endif
    }
    FineTimer(const FineTimer&) = delete;
    FineTimer& operator=(const FineTimer&) = delete;
};

constexpr double kMaxLag = 0.1;  // s behind the wall clock before sim time is dropped

}  // namespace

SimRunner::SimRunner(const DroneParams& params, std::vector<std::string> drone_cli, std::string sitl_bin,
                     std::filesystem::path workdir)
    : session_(params, std::move(sitl_bin), std::move(workdir)), drone_cli_(std::move(drone_cli)) {}

SimRunner::~SimRunner() { stop(); }

void SimRunner::start() {
    stop();
    stop_ = false;
    thread_ = std::thread([this] { run(); });
}

void SimRunner::stop() {
    stop_ = true;
    if (thread_.joinable()) {
        thread_.join();
    }
}

void SimRunner::setRc(const RcChannels& rc) {
    std::lock_guard<std::mutex> lock(mutex_);
    rc_ = rc;
}

void SimRunner::requestReset() { reset_ = true; }

void SimRunner::setCollisionWorld(std::shared_ptr<const CollisionWorld> world) {
    std::lock_guard<std::mutex> lock(mutex_);
    world_ = std::move(world);
    world_dirty_ = true;
}

void SimRunner::setAtmosphere(const Atmosphere& a) {
    std::lock_guard<std::mutex> lock(mutex_);
    atmosphere_ = a;
    atmosphere_dirty_ = true;
}

void SimRunner::setSpawn(const Vec3& ground, double yaw) {
    std::lock_guard<std::mutex> lock(mutex_);
    spawn_ = ground;
    spawn_yaw_ = yaw;
}

void SimRunner::setSurfaces(std::vector<AeroPlane> planes) {
    std::lock_guard<std::mutex> lock(mutex_);
    surfaces_ = std::move(planes);
    surfaces_dirty_ = true;
}

SimSnapshot SimRunner::snapshot() const {
    std::lock_guard<std::mutex> lock(mutex_);
    return snap_;
}

void SimRunner::publish(RunnerPhase phase, const std::string& message) {
    const Drone& d = session_.drone();
    std::lock_guard<std::mutex> lock(mutex_);
    snap_.phase = phase;
    snap_.message = message;
    snap_.sim_time = session_.time();
    snap_.state = d.state();
    snap_.motors = session_.motors().cmd;
    snap_.battery_v = d.sensors().battery_v;
    snap_.battery_a = d.sensors().battery_a;
    snap_.used_mah = d.battery().consumedMah();
    // Disarmed, Betaflight outputs exactly the minimum (1000); armed it idles above it.
    // (Negative while crash flip reverses the motors.)
    snap_.armed = std::fabs(session_.motors().raw[0]) > 1000.5F;
    snap_.on_ground = d.onGround();
    snap_.slips = session_.slips();
    snap_.lag_events = lag_events_;
    snap_.propwash = 0.0;
    snap_.motor_temp_c = 0.0;
    snap_.prop_damage = 0.0;
    for (int i = 0; i < kMotorCount; ++i) {
        snap_.propwash = std::max(snap_.propwash, d.vortexRing(i));
        snap_.motor_temp_c = std::max(snap_.motor_temp_c, d.motor(i).temperature());
        snap_.prop_damage = std::max(snap_.prop_damage, d.propDamage(i));
    }
    snap_.gust = d.gust().norm();
    snap_.battery_temp_c = d.battery().temperature();
    snap_.contacts = static_cast<int>(d.contacts().size());
    snap_.app_clients = app_bridge_.clients();
    snap_.reboots = reboots_;
    snap_.log_path = log_.path().string();
    snap_.impacts = d.impacts();
    snap_.last_impact_speed = d.lastImpactSpeed();
    if (session_.osd().draws() != snap_.osd_draws) {
        snap_.osd_draws = session_.osd().draws();
        snap_.osd = session_.osd().text();
    }
}

void SimRunner::waitForBattery(const RcChannels& neutral) {
    // Betaflight sets the cell count once the voltage has read steady for about a second
    // at rest; armed under load it never does, and the OSD shows 0.00 V per cell all
    // flight. A real quad has long done this by the time the goggles show a picture.
    const double until = session_.time() + kBatteryWaitMax;
    while (!stop_ && session_.time() < until && session_.batteryCells() <= 0) {
        session_.step(neutral);
    }
}

void SimRunner::run() {
    const FineTimer fine_timer;
    std::string error;
    if (!session_.linkOk()) {
        publish(RunnerPhase::Failed, "cannot bind UDP ports 9001/9002 (another sim running?)");
        return;
    }
    publish(RunnerPhase::Configuring);
    // The drone's own mode assignments (aux lines of its diff) replace the default ones.
    const bool own_modes = std::any_of(drone_cli_.begin(), drone_cli_.end(),
                                       [](const std::string& l) { return l.rfind("aux ", 0) == 0; });
    std::vector<std::string> setup = defaultSetupCommands(!own_modes);
    setup.insert(setup.end(), drone_cli_.begin(), drone_cli_.end());
    if (!session_.ensureConfigured(setup, error)) {
        publish(RunnerPhase::Failed, error);
        return;
    }
    publish(RunnerPhase::Booting);
    if (!session_.start(error)) {
        publish(RunnerPhase::Failed, error);
        return;
    }

    // Fast-forward Betaflight's boot with the drone on the floor and sticks neutral.
    const RcChannels neutral = neutralRc();
    while (!stop_ && session_.time() < kBootFastForward) {
        session_.step(neutral);
        if (session_.steps() % 4000 == 0) {
            publish(RunnerPhase::Booting);
        }
    }
    waitForBattery(neutral);

    // The Betaflight App in a browser connects through this (ws://127.0.0.1:5770). If the
    // port is taken (a second sim), the App can still use tcp://127.0.0.1:5761 directly.
    app_bridge_.start();
    log_.open(session_.workdir() / "logs");

    auto wall0 = Clock::now();
    double sim0 = session_.time();
    while (!stop_) {
        if (!session_.running()) {
            if (!session_.rebooted()) {
                publish(RunnerPhase::Failed, "SITL exited unexpectedly (see sitl.log)");
                app_bridge_.stop();
                return;
            }
            // "Save and reboot" from the App: start the firmware again, drone untouched.
            ++reboots_;
            publish(RunnerPhase::Booting, "Betaflight is rebooting");
            if (!session_.reboot(error)) {
                publish(RunnerPhase::Failed, error);
                app_bridge_.stop();
                return;
            }
            wall0 = Clock::now();
            sim0 = session_.time();
        }
        if (reset_.exchange(false)) {
            // A fresh pack: on a real quad plugging it in powers the flight controller up
            // again, so Betaflight's timers, mAh used and arming state start over.
            {
                std::lock_guard<std::mutex> lock(mutex_);
                session_.setSpawn(spawn_, spawn_yaw_);
            }
            session_.resetDrone(session_.restingAtOrigin());
            upright_.reset();
            session_.stop();
            ++reboots_;
            publish(RunnerPhase::Booting, "Fresh pack: Betaflight starts again");
            if (!session_.reboot(error)) {
                publish(RunnerPhase::Failed, error);
                app_bridge_.stop();
                return;
            }
            const double until = session_.time() + kBootFastForward;
            while (!stop_ && session_.time() < until) {
                session_.step(neutral);
            }
            waitForBattery(neutral);
            log_.open(session_.workdir() / "logs");
            wall0 = Clock::now();
            sim0 = session_.time();
        }
        if (paused_) {
            // Sim time stands still; the wall clock starts over when the flight resumes.
            wall0 = Clock::now();
            sim0 = session_.time();
            publish(RunnerPhase::Running);
            std::this_thread::sleep_for(std::chrono::milliseconds(5));
            continue;
        }
        RcChannels rc;
        {
            std::lock_guard<std::mutex> lock(mutex_);
            rc = rc_;
            if (surfaces_dirty_) {
                session_.drone().environment().surfaces = surfaces_;
                surfaces_dirty_ = false;
            }
            if (world_dirty_) {
                session_.drone().environment().world = world_;
                world_dirty_ = false;
            }
            if (atmosphere_dirty_) {
                session_.drone().setAtmosphere(atmosphere_);
                atmosphere_dirty_ = false;
            }
        }
        const double wall = std::chrono::duration<double>(Clock::now() - wall0).count();
        double target = sim0 + wall;
        if (target - session_.time() > kMaxLag) {
            // The host could not keep up (debugger, sleep, overload): drop the backlog
            // instead of fast-forwarding a burst of flight.
            ++lag_events_;
            sim0 = session_.time() - wall;
            target = session_.time();
        }
        while (session_.time() + LockstepSession::kDt <= target && !stop_) {
            // A step that got no answer may mean SITL has exited ("Save and reboot").
            // Stop here so the check above sees it: otherwise every remaining step of
            // the batch waits out its timeout, freezing the sim for up to 40 s.
            if (!session_.step(rc) && !session_.running()) {
                break;
            }
            if (auto_upright_) {
                upright_.update(session_.drone(), std::fabs(session_.motors().raw[0]) > 1000.5F, LockstepSession::kDt);
            }
            log_.sample(session_.time(), session_.drone(), session_.motors(), rc, session_.slips());
        }
        publish(RunnerPhase::Running);
        std::this_thread::sleep_for(std::chrono::microseconds(500));
    }
    app_bridge_.stop();
    log_.close();
    session_.stop();
    publish(RunnerPhase::Stopped);
}

}  // namespace fpv::sitl
