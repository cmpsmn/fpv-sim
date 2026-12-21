#pragma once

// Interactive sim: runs a LockstepSession on its own thread and paces sim time to the
// wall clock. The physics thread owns the clock; the renderer only reads snapshots, so a
// slow frame never changes the flight.

#include "fpv/upright.hpp"

#include <atomic>
#include <memory>
#include <mutex>
#include <string>
#include <thread>

#include "fpv/sitl/flight_log.hpp"
#include "fpv/sitl/session.hpp"
#include "fpv/sitl/ws_bridge.hpp"

namespace fpv::sitl {

enum class RunnerPhase { Stopped, Configuring, Booting, Running, Failed };

struct SimSnapshot {
    RunnerPhase phase = RunnerPhase::Stopped;
    std::string message;  ///< error text when Failed
    double sim_time = 0.0;
    RigidState state;
    std::array<double, kMotorCount> motors{};
    double battery_v = 0.0;
    double battery_a = 0.0;
    double used_mah = 0.0;
    bool armed = false;
    bool on_ground = true;
    long slips = 0;
    long lag_events = 0;  ///< times the host fell behind real time and sim time was dropped
    double propwash = 0.0;  ///< strongest vortex ring / propwash intensity of the rotors, 0..1
    double gust = 0.0;           ///< speed of the room gust or outdoor turbulence, m/s
    double motor_temp_c = 0.0;   ///< hottest motor
    double battery_temp_c = 0.0;
    double prop_damage = 0.0;    ///< most damaged prop, 0..1
    int contacts = 0;           ///< current overlaps with the map
    long impacts = 0;           ///< hits faster than 1 m/s since the last reset
    double last_impact_speed = 0.0;  ///< m/s
    std::vector<std::string> osd;    ///< Betaflight OSD rows (UTF-8), empty until the first draw
    long osd_draws = 0;
    int app_clients = 0;  ///< Betaflight App connections through the WebSocket bridge
    long reboots = 0;     ///< times Betaflight rebooted itself (App "Save and reboot")
    std::string log_path; ///< this pack's flight log CSV (empty when logging failed)
};

class SimRunner {
public:
    /// `drone_cli` is the drone's Betaflight setup (betaflight.txt), applied after the
    /// fpv-sim switch setup.
    SimRunner(const DroneParams& params, std::vector<std::string> drone_cli, std::string sitl_bin,
              std::filesystem::path workdir);
    ~SimRunner();
    SimRunner(const SimRunner&) = delete;
    SimRunner& operator=(const SimRunner&) = delete;

    /// Configures SITL if needed, boots it and starts flying, all on the sim thread.
    void start();
    void stop();

    void setRc(const RcChannels& rc);
    /// A fresh pack: the drone back on the pad, full battery, and Betaflight restarted
    /// (as plugging in a pack powers the flight controller up), so its timer and mAh reset.
    void requestReset();
    /// Freezes the flight (pause menu): no physics steps and no Betaflight steps, so the
    /// drone hangs where it is, armed or not, and carries on from there when unpaused.
    void setPaused(bool paused) { paused_ = paused; }
    [[nodiscard]] bool paused() const { return paused_; }
    /// Turn the drone the right way up after it rests tipped over, disarmed (default on).
    void setAutoUpright(bool on) { auto_upright_ = on; }

    /// Walls and ceilings for the aero surface effects (world NED; the floor is implicit).
    void setSurfaces(std::vector<AeroPlane> planes);
    /// Static map for collisions (built by the caller; null removes it).
    void setCollisionWorld(std::shared_ptr<const CollisionWorld> world);
    /// Temperature, elevation, room volume or outdoor turbulence (applied between steps).
    void setAtmosphere(const Atmosphere& a);
    /// Where the drone starts after the next reset (see LockstepSession::setSpawn).
    void setSpawn(const Vec3& ground, double yaw);

    [[nodiscard]] SimSnapshot snapshot() const;

    /// Sim time fast-forwarded after boot, before the pilot gets control.
    /// The boot grace time is off in the sim (pwr_on_arm_grace 0: a real quad has booted
    /// while the goggles start), so this only covers the gyro calibration (1.25 s by
    /// default). It keeps a fresh pack (R) quick.
    static constexpr double kBootFastForward = 1.5;
    /// Longest extra fast-forward at rest until Betaflight has detected the pack.
    static constexpr double kBatteryWaitMax = 4.0;

private:
    void run();
    void publish(RunnerPhase phase, const std::string& message = {});
    void waitForBattery(const RcChannels& neutral);

    LockstepSession session_;
    std::vector<std::string> drone_cli_;
    std::thread thread_;
    std::atomic<bool> stop_{false};
    std::atomic<bool> reset_{false};
    std::atomic<bool> paused_{false};
    std::atomic<bool> auto_upright_{true};
    UprightAssist upright_;

    mutable std::mutex mutex_;
    RcChannels rc_ = neutralRc();
    std::vector<AeroPlane> surfaces_;
    bool surfaces_dirty_ = false;
    Atmosphere atmosphere_;
    bool atmosphere_dirty_ = false;
    Vec3 spawn_{};
    double spawn_yaw_ = 0.0;
    std::shared_ptr<const CollisionWorld> world_;
    bool world_dirty_ = false;
    SimSnapshot snap_;
    long lag_events_ = 0;
    long reboots_ = 0;
    WsBridge app_bridge_;
    FlightLog log_;
};

}  // namespace fpv::sitl
