include(FetchContent)
FetchContent_Declare(
    nlohmann_json
    URL https://github.com/nlohmann/json/releases/download/v3.11.3/json.tar.xz
    DOWNLOAD_EXTRACT_TIMESTAMP TRUE
)
FetchContent_MakeAvailable(nlohmann_json)

# Built-in presets: drones/<name>/drone.json embedded as strings.
set(FPV_PRESET_JSON "${PROJECT_SOURCE_DIR}/drones/pavo20-pro-ii-4s/drone.json")
set(FPV_PRESET_HEADER "${CMAKE_CURRENT_BINARY_DIR}/generated/fpv/preset_pavo20.inc")
add_custom_command(
    OUTPUT "${FPV_PRESET_HEADER}"
    COMMAND ${CMAKE_COMMAND} -DINPUT=${FPV_PRESET_JSON} -DOUTPUT=${FPV_PRESET_HEADER} -DNAME=kPavo20Json
            -P ${CMAKE_CURRENT_SOURCE_DIR}/cmake_embed.cmake
    DEPENDS "${FPV_PRESET_JSON}" ${CMAKE_CURRENT_SOURCE_DIR}/cmake_embed.cmake
)

set(FPV_PRESET_CLI "${PROJECT_SOURCE_DIR}/drones/pavo20-pro-ii-4s/betaflight.txt")
set(FPV_PRESET_CLI_HEADER "${CMAKE_CURRENT_BINARY_DIR}/generated/fpv/preset_pavo20_cli.inc")
add_custom_command(
    OUTPUT "${FPV_PRESET_CLI_HEADER}"
    COMMAND ${CMAKE_COMMAND} -DINPUT=${FPV_PRESET_CLI} -DOUTPUT=${FPV_PRESET_CLI_HEADER} -DNAME=kPavo20Cli
            -P ${CMAKE_CURRENT_SOURCE_DIR}/cmake_embed.cmake
    DEPENDS "${FPV_PRESET_CLI}" ${CMAKE_CURRENT_SOURCE_DIR}/cmake_embed.cmake
)

add_library(fpvcore STATIC
    src/version.cpp
    src/battery.cpp
    src/powertrain.cpp
    src/prop_bem.cpp
    src/aero.cpp
    src/drone.cpp
    src/drone_spec.cpp
    src/presets.cpp
    src/analysis.cpp
    "${FPV_PRESET_HEADER}"
    "${FPV_PRESET_CLI_HEADER}"
)
target_include_directories(fpvcore PUBLIC include PRIVATE "${CMAKE_CURRENT_BINARY_DIR}/generated")
target_link_libraries(fpvcore PRIVATE fpv_warnings nlohmann_json::nlohmann_json)
