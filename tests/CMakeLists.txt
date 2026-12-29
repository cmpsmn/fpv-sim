include(FetchContent)
FetchContent_Declare(
    Catch2
    GIT_REPOSITORY https://github.com/catchorg/Catch2.git
    GIT_TAG v3.7.1
    GIT_SHALLOW TRUE
)
FetchContent_MakeAvailable(Catch2)
list(APPEND CMAKE_MODULE_PATH ${catch2_SOURCE_DIR}/extras)
include(CTest)
include(Catch)

add_executable(fpv_tests test_packets.cpp test_physics.cpp test_model.cpp test_aero.cpp test_sensors.cpp test_collision.cpp test_osd.cpp test_replay.cpp test_flight_replay.cpp test_app_link.cpp test_realism.cpp)
target_link_libraries(fpv_tests PRIVATE fpvsitl fpvcore Catch2::Catch2WithMain fpv_warnings)
catch_discover_tests(fpv_tests)
