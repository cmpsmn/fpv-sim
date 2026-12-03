#include <catch2/catch_test_macros.hpp>

#include <cstring>

#include "fpv/sitl/packets.hpp"
#include "fpv/version.hpp"

TEST_CASE("SITL packet sizes match the wire format", "[packets]") {
    using namespace fpv::sitl;
    CHECK(sizeof(FdmPacket) == 192);
    CHECK(sizeof(RcPacket) == 40);
    CHECK(sizeof(ServoPacket) == 16);
    CHECK(sizeof(ServoPacketRaw) == 68);
}

TEST_CASE("SITL port constants", "[packets]") {
    using namespace fpv::sitl;
    CHECK(kPortPwmRaw == 9001);
    CHECK(kPortPwm == 9002);
    CHECK(kPortState == 9003);
    CHECK(kPortRc == 9004);
    CHECK(kPortUart1 == 5761);
}

TEST_CASE("version string", "[version]") {
    CHECK(std::strcmp(fpv::kVersion, "0.0.1") == 0);
    CHECK(std::strcmp(fpv::version(), "0.0.1") == 0);
}
