#pragma once
// The sim's own flight log: a CSV per pack (each start and each fresh pack, R), so a
// flight can be looked at afterwards. Betaflight's blackbox can't write a file in SITL.
//
// <workdir>/logs/flight-YYYYMMDD-HHMMSS.csv, 250 rows per second of sim time. The
// newest kKeep files are kept.

#include <array>
#include <cstdio>
#include <filesystem>

#include "fpv/drone.hpp"
#include "fpv/sitl/link.hpp"
#include "fpv/sitl/packets.hpp"

namespace fpv::sitl {

class FlightLog {
public:
    static constexpr double kInterval = 1.0 / 250.0;
    static constexpr int kKeep = 10;  // ~3 MB per minute of flight

    ~FlightLog() { close(); }
    /// Starts a new file in `dir`. Returns false when it can't be written (logging off).
    bool open(const std::filesystem::path& dir);
    void close();
    /// Writes a row when kInterval of sim time has passed since the last one.
    void sample(double t, const Drone& d, const MotorOutputs& m, const std::array<uint16_t, 16>& rc, long slips);
    [[nodiscard]] const std::filesystem::path& path() const { return path_; }

private:
    std::FILE* f_ = nullptr;
    std::filesystem::path path_;
    double next_ = 0.0;
};

}  // namespace fpv::sitl
