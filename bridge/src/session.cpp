#include "fpv/sitl/session.hpp"

#include <cmath>
#include <cstdlib>
#include <fstream>
#include <map>
#include <set>
#include <sstream>
#include <tuple>

namespace fpv::sitl {

namespace {

constexpr const char* kConfigMarker = "fpv-config.txt";

std::string joinLines(const std::vector<std::string>& lines) {
    std::string s;
    for (const auto& l : lines) {
        s += l;
        s += '\n';
    }
    return s;
}

std::string readFile(const std::filesystem::path& p) {
    std::ifstream f(p);
    std::stringstream ss;
    ss << f.rdbuf();
    return ss.str();
}

}  // namespace

RcChannels neutralRc() {
    RcChannels ch{};
    ch.fill(1000);
    ch[0] = ch[1] = ch[3] = 1500;
    return ch;
}

std::vector<std::string> defaultSetupCommands(bool default_modes) {
    std::vector<std::string> cmds;
    if (default_modes) {
        cmds.emplace_back("aux 0 0 0 1700 2100 0 0");  // ARM on AUX1
        cmds.emplace_back("aux 1 1 1 1700 2100 0 0");  // ANGLE on AUX2
    }
    const std::vector<std::string> base{
        // Battery voltage, current and motor RPM come from the simulator (patched SITL).
        "set battery_meter = ADC",
        "set current_meter = ADC",
        "set motor_pwm_protocol = DSHOT300",
        "set dshot_bidir = ON",
        // No 5 s arming lockout after power-on: the sim fast-forwards only the gyro
        // calibration, so a fresh pack (R) is ready in about a second.
        "set pwr_on_arm_grace = 0",
    };
    cmds.insert(cmds.end(), base.begin(), base.end());
    const std::vector<std::string> osd = osdSetupCommands();
    cmds.insert(cmds.end(), osd.begin(), osd.end());
    return cmds;
}

std::vector<std::string> cliChanges(const std::vector<std::string>& before, const std::vector<std::string>& after) {
    // Each command sets something: "set name" in a PID/rate profile context, "aux N" a
    // mode slot, anything else (feature, serial) is its own key. A key whose last line
    // differs between `before` and `after` is a change, so removing a line that overrode
    // another (a quick tune reset) applies the line underneath again.
    struct Slot {
        int pid = 0;
        int rate = 0;
        std::string line;
    };
    using Key = std::tuple<int, int, std::string>;
    auto effective = [](const std::vector<std::string>& lines, std::vector<Key>& order, int& pid, int& rate) {
        std::map<Key, Slot> out;
        pid = 0;
        rate = 0;
        for (const std::string& l : lines) {
            if (l.rfind("profile ", 0) == 0) {
                pid = std::atoi(l.c_str() + 8);
                continue;
            }
            if (l.rfind("rateprofile ", 0) == 0) {
                rate = std::atoi(l.c_str() + 12);
                continue;
            }
            std::string name = l;
            if (l.rfind("set ", 0) == 0) {
                const std::size_t b = l.find_first_not_of(' ', 4);
                name = "set " + l.substr(b, l.find_first_of(" =", b) - b);
            } else if (l.rfind("aux ", 0) == 0) {
                name = l.substr(0, l.find(' ', 4));
            }
            const Key k{pid, rate, name};
            if (out.find(k) == out.end()) {
                order.push_back(k);
            }
            out[k] = {pid, rate, l};
        }
        return out;
    };
    std::vector<Key> order_before, order_after;
    int pid0 = 0, rate0 = 0, pid1 = 0, rate1 = 0;
    const auto old_map = effective(before, order_before, pid0, rate0);
    const auto new_map = effective(after, order_after, pid1, rate1);
    std::vector<std::string> out;
    int cur_pid = -1, cur_rate = -1;
    for (const Key& k : order_after) {
        const Slot& e = new_map.at(k);
        const auto old = old_map.find(k);
        if (old != old_map.end() && old->second.line == e.line) {
            continue;
        }
        if (e.pid != cur_pid) {
            out.push_back("profile " + std::to_string(e.pid));
            cur_pid = e.pid;
        }
        if (e.rate != cur_rate) {
            out.push_back("rateprofile " + std::to_string(e.rate));
            cur_rate = e.rate;
        }
        out.push_back(e.line);
    }
    if (!out.empty() || pid0 != pid1 || rate0 != rate1) {
        out.push_back("profile " + std::to_string(pid1));
        out.push_back("rateprofile " + std::to_string(rate1));
    }
    return out;
}

RigidState LockstepSession::restingAtOrigin() const {
    RigidState s;
    s.position = spawn_ + Vec3{0.0, 0.0, -drone_.lowestPoint()};
    s.attitude = {std::cos(spawn_yaw_ / 2), 0.0, 0.0, std::sin(spawn_yaw_ / 2)};
    return s;
}

LockstepSession::LockstepSession(const DroneParams& params, std::string sitl_bin, std::filesystem::path workdir)
    : sitl_bin_(std::move(sitl_bin)), workdir_(std::move(workdir)), drone_(params, 1.0) {
    osd_link_.on_frame = [this](uint8_t cmd, const uint8_t* p, std::size_t n) {
        if (cmd == OsdScreen::kMspDisplayPort) {
            osd_.apply(p, n);
        } else if (cmd == kMspBatteryState && n >= 1) {
            battery_cells_ = p[0];
        }
    };
    drone_.reset(restingAtOrigin(), 1.0);
}

bool LockstepSession::boot(std::string& error, bool keep_drone) {
    std::filesystem::create_directories(workdir_);
    proc_ = std::make_unique<SitlProcess>();
    if (!keep_drone) {
        drone_.reset(restingAtOrigin(), 1.0);
        t_ = 0.0;
        steps_ = 0;
        slips_ = 0;
    }
    osd_link_.close();
    osd_ = OsdScreen();
    battery_cells_ = -1;
    if (!proc_->start(sitl_bin_, workdir_.string(), (workdir_ / "sitl.log").string())) {
        error = "failed to start SITL: " + sitl_bin_;
        return false;
    }
    // Until SITL's main loop runs it ignores FDM packets. Keep offering the first packet
    // without advancing time until it answers, so boot does not count as slips.
    const RcChannels rc = neutralRc();
    for (int i = 0; i < 2000 && proc_->running(); ++i) {  // up to about 10 s
        link_.sendRc(t_ + kDt, rc);
        if (link_.exchange(makeFdmPacket(drone_, t_ + kDt), motors_, 5)) {
            t_ += kDt;
            drone_.step(motors_.cmd, kDt);
            ++steps_;
            return true;
        }
    }
    error = proc_->running() ? "SITL did not answer"
                             : "SITL exited during boot, code " + std::to_string(proc_->exitCode()) + " (see sitl.log)";
    proc_->stop();
    return false;
}

bool LockstepSession::ensureConfigured(const std::vector<std::string>& commands, std::string& error) {
    const std::string wanted = joinLines(commands);
    const auto marker = workdir_ / kConfigMarker;
    std::vector<std::string> all;
    if (std::filesystem::exists(workdir_ / "eeprom.bin") && std::filesystem::exists(marker)) {
        // Keep the flight controller's own settings (changed in the Betaflight App) and
        // apply only what changed in the drone's settings since the last run.
        std::vector<std::string> before;
        std::istringstream in(readFile(marker));
        for (std::string l; std::getline(in, l);) {
            before.push_back(l);
        }
        all = cliChanges(before, commands);
        if (all.empty()) {
            return true;
        }
    } else {
        // A new flight controller: Betaflight's defaults plus the drone's settings.
        all.emplace_back("defaults nosave");
        all.insert(all.end(), commands.begin(), commands.end());
    }
    if (!boot(error)) {
        return false;
    }
    all.emplace_back("save");
    CliSession cli;
    cli.begin(kPortUart1, all);
    const long limit = static_cast<long>(30.0 / kDt);
    const RcChannels rc = neutralRc();
    // While it saves, the firmware stops answering; a short timeout keeps this quick.
    for (long n = 0; !cli.done() && proc_->running() && n < limit; ++n) {
        step(rc, 2);
        cli.poll();
    }
    cli_transcript_ = cli.transcript();
    if (!cli.done()) {
        error = "CLI configuration did not finish";
        if (!proc_->running()) {
            error += " (SITL exited, code " + std::to_string(proc_->exitCode()) + ", see sitl.log)";
        }
        error += ":\n" + cli.transcript();
        proc_->stop();
        return false;
    }
    proc_->waitExit(2000);
    proc_->stop();
    std::ofstream(marker) << wanted;
    return true;
}

bool LockstepSession::start(std::string& error) { return boot(error); }

bool LockstepSession::reboot(std::string& error) { return boot(error, true); }

bool LockstepSession::step(const RcChannels& rc, int timeout_ms) {
    t_ += kDt;
    if (steps_ % kRcDivider == 0) {
        link_.sendRc(t_, rc);
    }
    const bool ok = link_.exchange(makeFdmPacket(drone_, t_), motors_, timeout_ms);
    if (!ok) {
        ++slips_;
    }
    drone_.step(motors_.cmd, kDt);
    ++steps_;
    // OSD at 500 Hz; (re)connect every 0.25 s until UART2 accepts.
    if (steps_ % kRcDivider == 0) {
        if (!osd_link_.connected() && !osd_link_.connecting() && steps_ % 2000 == 0) {
            osd_link_.connect(kPortUart2);
        }
        osd_link_.poll();
    }
    return ok;
}

int LockstepSession::batteryCells() {
    if (osd_link_.connected() && steps_ - battery_asked_ >= 800) {
        battery_asked_ = steps_;
        osd_link_.request(kMspBatteryState);
    }
    return battery_cells_;
}

void LockstepSession::resetDrone(const RigidState& s) { drone_.reset(s, 1.0); }

void LockstepSession::stop() {
    if (proc_) {
        proc_->stop();
    }
}

bool LockstepSession::running() { return proc_ && proc_->running(); }

}  // namespace fpv::sitl
