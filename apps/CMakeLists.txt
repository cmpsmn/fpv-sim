# Command-line tools. The Godot app lives in game/ (Phase 0, M0.4).
if(UNIX)
    add_executable(fpv-headless headless/main.cpp)
    target_link_libraries(fpv-headless PRIVATE fpvsitl fpvcore fpv_warnings)
    add_executable(fpv-replay replay/main.cpp)
    target_link_libraries(fpv-replay PRIVATE fpvsitl fpvcore fpv_warnings)
endif()

add_executable(fpv-drone-info drone_info/main.cpp)
target_link_libraries(fpv-drone-info PRIVATE fpvcore fpv_warnings)

add_executable(fpv-fit fit/main.cpp)
target_link_libraries(fpv-fit PRIVATE fpvcore fpv_warnings)

find_package(Threads REQUIRED)
add_executable(fpv-fit-flight fit_flight/main.cpp)
target_link_libraries(fpv-fit-flight PRIVATE fpvcore fpv_warnings Threads::Threads)
