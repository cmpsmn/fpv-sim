#include "fpv/sitl/osd.hpp"

#include <algorithm>
#include <cstdio>

namespace fpv::sitl {

namespace {

// MSP_DISPLAYPORT sub-commands (Betaflight io/displayport_msp.h).
constexpr uint8_t kHeartbeat = 0;
constexpr uint8_t kRelease = 1;
constexpr uint8_t kClear = 2;
constexpr uint8_t kWriteString = 3;
constexpr uint8_t kDraw = 4;

void appendUtf8(std::string& s, char32_t c) {
    if (c < 0x80) {
        s.push_back(static_cast<char>(c));
    } else if (c < 0x800) {
        s.push_back(static_cast<char>(0xC0 | (c >> 6)));
        s.push_back(static_cast<char>(0x80 | (c & 0x3F)));
    } else {
        s.push_back(static_cast<char>(0xE0 | (c >> 12)));
        s.push_back(static_cast<char>(0x80 | ((c >> 6) & 0x3F)));
        s.push_back(static_cast<char>(0x80 | (c & 0x3F)));
    }
}

}  // namespace

OsdScreen::OsdScreen(int cols, int rows)
    : cols_(cols),
      rows_(rows),
      back_(static_cast<std::size_t>(cols * rows), 0x20),
      front_(static_cast<std::size_t>(cols * rows), 0x20) {}

void OsdScreen::apply(const uint8_t* p, std::size_t n) {
    if (n == 0) {
        return;
    }
    switch (p[0]) {
        case kHeartbeat:
            active_ = true;
            break;
        case kRelease:
            active_ = false;
            std::fill(back_.begin(), back_.end(), uint8_t{0x20});
            front_ = back_;
            ++draws_;
            break;
        case kClear:
            std::fill(back_.begin(), back_.end(), uint8_t{0x20});
            break;
        case kWriteString: {
            if (n < 4) {
                break;
            }
            const int row = p[1];
            int col = p[2];
            if (row >= rows_) {
                break;
            }
            for (std::size_t i = 4; i < n && col < cols_; ++i, ++col) {
                back_[static_cast<std::size_t>(row * cols_ + col)] = p[i];
            }
            break;
        }
        case kDraw:
            active_ = true;
            front_ = back_;
            ++draws_;
            break;
        default:
            break;  // options, system elements, font upload: not needed
    }
}

uint8_t OsdScreen::at(int row, int col) const {
    if (row < 0 || row >= rows_ || col < 0 || col >= cols_) {
        return 0x20;
    }
    return front_[static_cast<std::size_t>(row * cols_ + col)];
}

std::vector<std::string> OsdScreen::text() const {
    std::vector<std::string> out(static_cast<std::size_t>(rows_));
    for (int r = 0; r < rows_; ++r) {
        std::string& line = out[static_cast<std::size_t>(r)];
        for (int c = 0; c < cols_; ++c) {
            appendUtf8(line, osdGlyph(at(r, c)));
        }
    }
    return out;
}

char32_t osdGlyph(uint8_t c) {
    // Betaflight's font keeps printable ASCII (upper case) where ASCII has it and puts its
    // symbols in the control range, at 0x5B.. and above 0x7F (drivers/osd_symbols.h).
    switch (c) {
        case 0x00: return U' ';
        case 0x01: return U'▮';  // RSSI
        case 0x02: return U'←';  // horizon right
        case 0x03: return U'→';  // horizon left / CMS cursor
        case 0x04: return U'▲';  // throttle
        case 0x05: return U'⌂';  // over home
        case 0x06: return U'V';       // volt
        case 0x07: return U'ₘ';  // mAh (subscript m)
        case 0x08: return U'°';  // stick overlay high / degree
        case 0x09: return U'·';
        case 0x0A: return U'.';
        case 0x0B: return U'+';
        case 0x0C: return U'M';
        case 0x0D: return U'F';
        case 0x0E: return U'C';
        case 0x0F: return U'F';
        case 0x10: return U'●';  // blackbox logging
        case 0x11: return U'⚑';  // home flag
        case 0x13: return U'-';       // horizon decoration
        case 0x14: return U'R';       // roll
        case 0x15: return U'P';       // pitch
        case 0x16: return U'|';
        case 0x17: return U'-';
        case 0x18: return U'N';
        case 0x19: return U'S';
        case 0x1A: return U'E';
        case 0x1B: return U'W';
        case 0x1C: return U'|';
        case 0x1D: return U'-';
        case 0x1E: return U'[';
        case 0x1F: return U']';
        case 0x60: case 0x61: case 0x62: case 0x63: return U'↓';
        case 0x64: case 0x65: case 0x66: case 0x67: return U'→';
        case 0x68: case 0x69: case 0x6A: case 0x6B: return U'↑';
        case 0x6C: case 0x6D: case 0x6E: case 0x6F: return U'←';
        case 0x70: return U'»';  // speed
        case 0x71: return U'Σ';  // total distance
        case 0x72: return U'─';  // crosshair line
        case 0x73: return U'┼';  // crosshair centre
        case 0x74: return U'─';
        case 0x75: return U'↑';
        case 0x76: return U'↓';
        case 0x79: return U'⏱';
        case 0x7A: return U'°';
        case 0x7B: return U'Q';       // link quality
        case 0x7D: return U'K';
        case 0x7E: return U'M';
        case 0x7F: return U'↕';  // altitude
        case 0x89: return U'φ';
        case 0x8A: return U'[';
        case 0x8B: return U'█';
        case 0x8C: return U'▌';
        case 0x8D: return U'░';
        case 0x8E: return U']';
        case 0x8F: return U']';
        case 0x90: case 0x91: case 0x92: case 0x93: case 0x94: case 0x95: case 0x96:
        case 0x97: return U'▯';  // battery
        case 0x98: return U'λ';
        case 0x99: case 0x9D: case 0x9E: case 0x9F: return U'»';
        case 0x9A: return U'A';       // amp
        case 0x9B: return U'⏻';  // on time
        case 0x9C: return U'✈';  // fly time
        default: break;
    }
    if (c >= 0x80 && c <= 0x88) {
        return U'─';  // artificial horizon bars
    }
    if (c >= 0x20 && c < 0x7F) {
        return static_cast<char32_t>(c);
    }
    return U' ';
}

int osdElementPosition(int x, int y) {
    // OSD_POS in osd/osd.h: 5 bits x, 5 bits y, x bit 5 at bit 10, profile 1 at bit 11.
    return (x & 0x1F) | ((y & 0x1F) << 5) | (((x >> 5) & 1) << 10) | (1 << 11);
}

std::vector<std::string> osdSetupCommands() {
    auto pos = [](const char* element, int x, int y) {
        char line[64];
        std::snprintf(line, sizeof(line), "set osd_%s_pos = %d", element, osdElementPosition(x, y));
        return std::string(line);
    };
    return {
        // UART2 (TCP 5762) carries MSP with VTX_MSP: Betaflight's MSP DisplayPort output.
        "serial UART2 131073 115200 57600 0 115200",
        "feature OSD",
        "set osd_displayport_device = MSP",
        "set vcd_video_system = HD",
        // A whoop layout on the 53 x 20 HD canvas.
        pos("crosshairs", 25, 9),
        pos("warnings", 20, 13),
        pos("flymode", 2, 17),
        pos("avg_cell_voltage", 2, 18),
        pos("vbat", 9, 18),
        pos("current", 17, 18),
        pos("mah_drawn", 25, 18),
        pos("throttle", 44, 17),
        pos("tim_2", 44, 18),
    };
}

}  // namespace fpv::sitl
