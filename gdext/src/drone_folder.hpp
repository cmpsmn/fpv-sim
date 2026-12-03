#pragma once

#include <cctype>
#include <string>

namespace fpv::gd {

/// Folder name for a drone: lower case letters and digits, other runs become '-'.
inline std::string droneFolder(const std::string& name) {
    std::string out;
    for (const char c : name) {
        if (std::isalnum(static_cast<unsigned char>(c))) {
            out.push_back(static_cast<char>(std::tolower(static_cast<unsigned char>(c))));
        } else if (!out.empty() && out.back() != '-') {
            out.push_back('-');
        }
    }
    while (!out.empty() && out.back() == '-') {
        out.pop_back();
    }
    return out.empty() ? "drone" : out;
}

}  // namespace fpv::gd
