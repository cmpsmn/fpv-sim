#include <catch2/catch_test_macros.hpp>

#include <string>
#include <vector>

#include "fpv/sitl/link.hpp"
#include "fpv/sitl/osd.hpp"

using namespace fpv::sitl;

namespace {

/// An MSP v1 frame as Betaflight pushes it ("$M>").
std::vector<uint8_t> frame(uint8_t cmd, const std::vector<uint8_t>& payload) {
    std::vector<uint8_t> f{'$', 'M', '>', static_cast<uint8_t>(payload.size()), cmd};
    uint8_t check = static_cast<uint8_t>(payload.size()) ^ cmd;
    for (uint8_t b : payload) {
        f.push_back(b);
        check ^= b;
    }
    f.push_back(check);
    return f;
}

std::vector<uint8_t> writeString(uint8_t row, uint8_t col, const std::string& s) {
    std::vector<uint8_t> p{3, row, col, 0};
    p.insert(p.end(), s.begin(), s.end());
    return p;
}

}  // namespace

TEST_CASE("OSD screen follows clear, write and draw", "[osd]") {
    OsdScreen osd;
    REQUIRE(osd.cols() == 53);
    REQUIRE(osd.rows() == 20);
    MspClient msp;
    msp.on_frame = [&](uint8_t cmd, const uint8_t* p, std::size_t n) {
        if (cmd == OsdScreen::kMspDisplayPort) {
            osd.apply(p, n);
        }
    };
    std::vector<uint8_t> stream;
    auto push = [&](const std::vector<uint8_t>& payload) {
        const std::vector<uint8_t> f = frame(OsdScreen::kMspDisplayPort, payload);
        stream.insert(stream.end(), f.begin(), f.end());
    };
    push({2});  // clear
    push(writeString(18, 9, std::string("17.4") + char(0x06)));
    push(writeString(17, 2, "ANGL"));
    // Arrives in two pieces, split inside a frame: nothing shows before the draw.
    msp.feed(stream.data(), 7);
    CHECK(osd.draws() == 0);
    msp.feed(stream.data() + 7, stream.size() - 7);
    CHECK(osd.draws() == 0);
    CHECK(osd.at(17, 2) == ' ');
    const std::vector<uint8_t> draw = frame(OsdScreen::kMspDisplayPort, {4});
    msp.feed(draw.data(), draw.size());
    CHECK(osd.draws() == 1);
    CHECK(osd.at(17, 2) == 'A');
    CHECK(osd.at(18, 13) == 0x06);

    const std::vector<std::string> text = osd.text();
    REQUIRE(text.size() == 20);
    CHECK(text[17].substr(0, 6) == "  ANGL");
    CHECK(text[18].substr(9, 5) == "17.4V");  // volt symbol as V
    CHECK(text[0] == std::string(53, ' '));

    // Off-screen writes are clipped, not wrapped.
    OsdScreen small(10, 2);
    const std::vector<uint8_t> w = writeString(1, 8, "ABCD");
    small.apply(w.data(), w.size());
    const uint8_t d = 4;
    small.apply(&d, 1);
    CHECK(small.at(1, 9) == 'B');
    CHECK(small.at(0, 0) == ' ');
}

TEST_CASE("OSD glyphs and element positions", "[osd]") {
    CHECK(osdGlyph('A') == U'A');
    CHECK(osdGlyph('7') == U'7');
    CHECK(osdGlyph(0x9A) == U'A');  // amp
    CHECK(osdGlyph(0x00) == U' ');
    // Betaflight OSD_POS(x, y) plus the profile 1 flag (0x800), as in osd/osd.h.
    CHECK(osdElementPosition(2, 18) == (2 | (18 << 5) | 0x800));
    CHECK(osdElementPosition(44, 18) == ((44 & 31) | (18 << 5) | 0x400 | 0x800));
    // The setup routes the OSD to UART2 as HD.
    const std::vector<std::string> cmds = osdSetupCommands();
    CHECK(cmds.front().rfind("serial UART2 131073", 0) == 0);
}
