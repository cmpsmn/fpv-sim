add_library(fpvsitl STATIC src/packets.cpp src/link.cpp)
target_include_directories(fpvsitl PUBLIC include)
target_link_libraries(fpvsitl PUBLIC fpvcore PRIVATE fpv_warnings)
