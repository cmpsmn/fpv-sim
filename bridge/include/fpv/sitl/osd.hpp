#pragma once

// Betaflight OSD over MSP DisplayPort (requirement F12).
//
// The patched SITL runs Betaflight's own OSD and CMS menus and sends them out of UART2
// (TCP 5762) as MSP_DISPLAYPORT messages, like a flight controller talking to HD goggles:
// clear, write string at (row, col), draw. OsdScreen keeps the grid; the game draws it
// over the FPV view. Glyphs use Betaflight's font codes; osdGlyph() maps them to Unicode
// until the game ships the Betaflight font itself.

#include <cstdint>
#include <string>
#include <vector>

namespace fpv::sitl {

class OsdScreen {
public:
    static constexpr uint8_t kMspDisplayPort = 182;
    static constexpr int kHdCols = 53;
    static constexpr int kHdRows = 20;

    OsdScreen(int cols = kHdCols, int rows = kHdRows);

    /// Applies one MSP_DISPLAYPORT payload.
    void apply(const uint8_t* payload, std::size_t n);

    [[nodiscard]] int cols() const { return cols_; }
    [[nodiscard]] int rows() const { return rows_; }
    /// Font code at (row, col) of the last drawn screen (0x20 when empty).
    [[nodiscard]] uint8_t at(int row, int col) const;
    /// The last drawn screen as UTF-8 text, one string per row, `cols` glyphs each.
    [[nodiscard]] std::vector<std::string> text() const;
    /// Counts completed draws (changes whenever the screen may have changed).
    [[nodiscard]] long draws() const { return draws_; }
    /// True between a heartbeat or draw and a release (CMS or OSD has the display).
    [[nodiscard]] bool active() const { return active_; }

private:
    int cols_;
    int rows_;
    std::vector<uint8_t> back_;
    std::vector<uint8_t> front_;
    long draws_ = 0;
    bool active_ = false;
};

/// Unicode stand-in for a Betaflight font code; always one code point, so the grid keeps
/// its columns.
char32_t osdGlyph(uint8_t code);

/// CLI lines that route the OSD to UART2 as HD MSP DisplayPort, set the battery warnings
/// and lay out a whoop OSD on the 53 x 20 HD canvas. A drone's own betaflight.txt comes
/// after these and wins.
std::vector<std::string> osdSetupCommands();

/// Betaflight's element position value for column `x`, row `y`, visible in OSD profile 1.
int osdElementPosition(int x, int y);

}  // namespace fpv::sitl
