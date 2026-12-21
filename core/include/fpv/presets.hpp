#pragma once

#include "fpv/drone.hpp"
#include "fpv/drone_spec.hpp"

namespace fpv {

/// BetaFPV Pavo20 Pro II 4S (94 mm ducted, LAVA 1104 5500 KV, Gemfan D2.2 3-blade 1.5 pitch)
/// on a GNB 4S 650 mAh 120C LiHV pack, O4 Air Unit Pro. Source of truth:
/// drones/pavo20-pro-ii-4s/drone.json, embedded at build time.
///
/// Published values come from the requirements doc (BetaFPV, GetFPV, Oscar Liang).
/// Everything else is derived by the model builder and will be fitted to blackbox logs
/// in M1.6: motor resistance and no-load current, prop coefficients, inertia, drag,
/// battery resistance.
DroneSpec pavo20ProII4SSpec();
DroneParams pavo20ProII4S();
/// The same with four identical, perfect powertrains and sensors (no build spread), for
/// tests that need exact symmetry.
DroneParams pavo20ProII4SIdeal();

}  // namespace fpv
