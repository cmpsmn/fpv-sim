# Command-line tools. The Godot app lives in game/ (Phase 0, M0.4).
if(UNIX)
    add_executable(fpv-headless headless/main.cpp)
    target_link_libraries(fpv-headless PRIVATE fpvsitl fpvcore fpv_warnings)
endif()
