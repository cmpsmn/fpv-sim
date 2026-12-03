#include "fpv/presets.hpp"

#include <stdexcept>

#include "fpv/drone_spec.hpp"
#include "fpv/preset_pavo20.inc"
#include "fpv/preset_pavo20_cli.inc"

namespace fpv {

DroneSpec pavo20ProII4SSpec() {
    std::string error;
    auto spec = parseDroneSpec(kPavo20Json, error);
    if (!spec) {
        throw std::runtime_error("built-in Pavo20 preset is invalid: " + error);
    }
    spec->betaflight_cli = parseCliLines(kPavo20Cli);
    return *spec;
}

DroneParams pavo20ProII4S() { return buildDrone(pavo20ProII4SSpec()); }

}  // namespace fpv
