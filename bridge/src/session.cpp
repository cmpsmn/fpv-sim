#include "fpv/sitl/session.hpp"

#include <fstream>
#include <sstream>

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

std::vector<std::string> defaultSetupCommands() {
    std::vector<std::string> cmds{
        "aux 0 0 0 1700 2100 0 0",  // ARM on AUX1
        "aux 1 1 1 1700 2100 0 0",  // ANGLE on AUX2
        // Battery voltage, current and motor RPM come from the simulator (patched SITL).
        "set battery_meter = ADC",
        "set current_meter = ADC",
        "set motor_pwm_protocol = DSHOT300",
        "set dshot_bidir = ON",
    };
    const std::vector<std::string> osd = osdSetupCommands();
    cmds.insert(cmds.end(), osd.begin(), osd.end());
    return cmds;
}

RigidState LockstepSession::restingAtOrigin() const {
    RigidState s;
    s.position = {0.0, 0.0, -drone_.lowestPoint()};
    return s;
}

LockstepSession::LockstepSession(const DroneParams& params, std::string sitl_bin, std::filesystem::path workdir)
    : sitl_bin_(std::move(sitl_bin)), workdir_(std::move(workdir)), drone_(params, 1.0) {
    osd_link_.on_frame = [this](uint8_t cmd, const uint8_t* p, std::size_t n) {
        if (cmd == OsdScreen::kMspDisplayPort) {
            osd_.apply(p, n);
        }
    };
    drone_.reset(restingAtOrigin(), 1.0);
}

bool LockstepSession::boot(std::string& error) {
    std::filesystem::create_directories(workdir_);
    proc_ = std::make_unique<SitlProcess>();
    drone_.reset(restingAtOrigin(), 1.0);
    t_ = 0.0;
    steps_ = 0;
    slips_ = 0;
    osd_link_.close();
    osd_ = OsdScreen();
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
    error = proc_->running() ? "SITL did not answer" : "SITL exited during boot (see sitl.log)";
    proc_->stop();
    return false;
}

bool LockstepSession::ensureConfigured(const std::vector<std::string>& commands, std::string& error) {
    const std::string wanted = joinLines(commands);
    const auto marker = workdir_ / kConfigMarker;
    if (std::filesystem::exists(workdir_ / "eeprom.bin") && std::filesystem::exists(marker) &&
        readFile(marker) == wanted) {
        return true;
    }
    if (!boot(error)) {
        return false;
    }
    // Start from Betaflight's defaults, so a value dropped from the drone's file (or left
    // by an older version of it) does not linger in the EEPROM.
    std::vector<std::string> all{"defaults nosave"};
    all.insert(all.end(), commands.begin(), commands.end());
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
        error = "CLI configuration did not finish:\n" + cli.transcript();
        proc_->stop();
        return false;
    }
    proc_->waitExit(2000);
    proc_->stop();
    std::ofstream(marker) << wanted;
    return true;
}

bool LockstepSession::start(std::string& error) { return boot(error); }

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
        if (!osd_link_.connected() && steps_ % 2000 == 0) {
            osd_link_.connect(kPortUart2);
        }
        osd_link_.poll();
    }
    return ok;
}

void LockstepSession::resetDrone(const RigidState& s) { drone_.reset(s, 1.0); }

void LockstepSession::stop() {
    if (proc_) {
        proc_->stop();
    }
}

bool LockstepSession::running() { return proc_ && proc_->running(); }

}  // namespace fpv::sitl
