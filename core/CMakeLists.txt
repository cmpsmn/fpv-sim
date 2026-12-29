include(FetchContent)
FetchContent_Declare(
    nlohmann_json
    URL https://github.com/nlohmann/json/releases/download/v3.11.3/json.tar.xz
    DOWNLOAD_EXTRACT_TIMESTAMP TRUE
)
FetchContent_MakeAvailable(nlohmann_json)

# Jolt Physics for collision queries (drone shape against the map). Only collision.cpp
# includes it. Cross-platform determinism keeps Mac and Linux results identical.
set(DOUBLE_PRECISION OFF CACHE BOOL "" FORCE)
set(CROSS_PLATFORM_DETERMINISTIC ON CACHE BOOL "" FORCE)
set(OVERRIDE_CXX_FLAGS OFF CACHE BOOL "" FORCE)
set(INTERPROCEDURAL_OPTIMIZATION OFF CACHE BOOL "" FORCE)
set(FLOATING_POINT_EXCEPTIONS_ENABLED OFF CACHE BOOL "" FORCE)
set(GENERATE_DEBUG_SYMBOLS OFF CACHE BOOL "" FORCE)
set(DEBUG_RENDERER_IN_DEBUG_AND_RELEASE OFF CACHE BOOL "" FORCE)
set(PROFILER_IN_DEBUG_AND_RELEASE OFF CACHE BOOL "" FORCE)
set(ENABLE_OBJECT_STREAM OFF CACHE BOOL "" FORCE)
set(ENABLE_ALL_WARNINGS OFF CACHE BOOL "" FORCE)
set(ENABLE_INSTALL OFF CACHE BOOL "" FORCE)
set(USE_AVX512 OFF CACHE BOOL "" FORCE)
FetchContent_Declare(
    JoltPhysics
    GIT_REPOSITORY https://github.com/jrouwe/JoltPhysics.git
    GIT_TAG v5.3.0
    GIT_SHALLOW TRUE
    SOURCE_SUBDIR Build
)
FetchContent_MakeAvailable(JoltPhysics)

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
    src/sensors.cpp
    src/collision.cpp
    src/drone.cpp
    src/upright.cpp
    src/drone_spec.cpp
    src/presets.cpp
    src/analysis.cpp
    src/replay.cpp
    src/flight_replay.cpp
    "${FPV_PRESET_HEADER}"
    "${FPV_PRESET_CLI_HEADER}"
)
target_include_directories(fpvcore PUBLIC include PRIVATE "${CMAKE_CURRENT_BINARY_DIR}/generated")
target_link_libraries(fpvcore PRIVATE fpv_warnings nlohmann_json::nlohmann_json Jolt)
