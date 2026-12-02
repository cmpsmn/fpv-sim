add_library(fpvcore STATIC
    src/version.cpp
    src/battery.cpp
    src/powertrain.cpp
    src/drone.cpp
    src/presets.cpp
    src/analysis.cpp
)
target_include_directories(fpvcore PUBLIC include)
target_link_libraries(fpvcore PRIVATE fpv_warnings)
