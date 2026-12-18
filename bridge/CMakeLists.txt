find_package(Threads REQUIRED)

add_library(fpvsitl STATIC src/packets.cpp src/net.cpp src/process.cpp src/link.cpp src/session.cpp src/runner.cpp src/osd.cpp src/ws_bridge.cpp src/flight_log.cpp)
target_include_directories(fpvsitl PUBLIC include)
target_link_libraries(fpvsitl PUBLIC fpvcore Threads::Threads PRIVATE fpv_warnings)
if(WIN32)
    # Winsock, and winmm for a 1 ms timer while the sim runs (runner.cpp).
    target_link_libraries(fpvsitl PUBLIC ws2_32 PRIVATE winmm)
endif()
