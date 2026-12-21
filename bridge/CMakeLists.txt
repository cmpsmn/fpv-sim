find_package(Threads REQUIRED)

add_library(fpvsitl STATIC src/packets.cpp src/link.cpp src/session.cpp src/runner.cpp src/osd.cpp src/ws_bridge.cpp src/flight_log.cpp)
target_include_directories(fpvsitl PUBLIC include)
target_link_libraries(fpvsitl PUBLIC fpvcore Threads::Threads PRIVATE fpv_warnings)
