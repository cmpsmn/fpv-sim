# Turns a text file into a C++ raw string literal header (used for built-in drone presets).
file(READ "${INPUT}" CONTENT)
file(WRITE "${OUTPUT}" "// Generated from ${INPUT}. Do not edit.\n#pragma once\ninline constexpr const char* ${NAME} = R\"fpvjson(${CONTENT})fpvjson\";\n")
