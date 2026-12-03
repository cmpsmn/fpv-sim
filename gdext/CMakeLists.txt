# Godot GDExtension: exposes the simulator to Godot as the FpvSim node.
# Output goes straight into the Godot project: game/bin/libfpvsim.{so,dylib}.
include(FetchContent)

set(GODOTCPP_TARGET "template_debug" CACHE STRING "godot-cpp build target")
FetchContent_Declare(
    godot-cpp
    GIT_REPOSITORY https://github.com/godotengine/godot-cpp.git
    GIT_TAG godot-4.5-stable  # works with Godot 4.5 and newer
    GIT_SHALLOW TRUE
)
FetchContent_MakeAvailable(godot-cpp)

add_library(fpvsim_gdext SHARED src/fpv_sim_node.cpp src/fpv_drone_lab.cpp src/register_types.cpp)
target_link_libraries(fpvsim_gdext PRIVATE godot-cpp fpvsitl fpvcore)
set_target_properties(
    fpvsim_gdext
    PROPERTIES
        OUTPUT_NAME "fpvsim"
        PREFIX "lib"
        CXX_VISIBILITY_PRESET hidden
        LIBRARY_OUTPUT_DIRECTORY "$<1:${PROJECT_SOURCE_DIR}/game/bin>"
        RUNTIME_OUTPUT_DIRECTORY "$<1:${PROJECT_SOURCE_DIR}/game/bin>"
)
