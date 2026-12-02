#pragma once

#include "fpv/drone.hpp"

namespace fpv {

/// BetaFPV Pavo20 Pro II 4S (94 mm ducted, LAVA 1104 5500 KV, Gemfan D2.2 3-blade 1.5 pitch)
/// on a GNB 4S 650 mAh 120C LiHV pack, O4 Air Unit Pro.
///
/// Published values come from the requirements doc (BetaFPV, GetFPV, Oscar Liang).
/// Values marked "estimate" are not published anywhere and will be fitted to blackbox
/// logs in M1.6: motor resistance and no-load current, prop coefficients, inertia,
/// drag, battery resistance.
DroneParams pavo20ProII4S();

}  // namespace fpv
