add_library(fpvcore STATIC src/version.cpp)
target_include_directories(fpvcore PUBLIC include)
target_link_libraries(fpvcore PRIVATE fpv_warnings)
