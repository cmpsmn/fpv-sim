cmake_minimum_required(VERSION 3.24)
project(fpvsim LANGUAGES C CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)
set(CMAKE_EXPORT_COMPILE_COMMANDS ON)
# The static libraries also go into the Godot extension (a shared library).
set(CMAKE_POSITION_INDEPENDENT_CODE ON)

if(NOT CMAKE_BUILD_TYPE AND NOT CMAKE_CONFIGURATION_TYPES)
    set(CMAKE_BUILD_TYPE Release CACHE STRING "Build type" FORCE)
endif()

option(FPV_BUILD_TESTS "Build the unit tests" ON)
option(FPV_BUILD_GDEXT "Build the Godot extension (fetches godot-cpp)" OFF)
option(FPV_WARNINGS_AS_ERRORS "Treat warnings as errors" OFF)

# Determinism: never add -ffast-math / -Ofast anywhere in this project.
add_library(fpv_warnings INTERFACE)
if(MSVC)
    target_compile_options(fpv_warnings INTERFACE /W4)
    if(FPV_WARNINGS_AS_ERRORS)
        target_compile_options(fpv_warnings INTERFACE /WX)
    endif()
else()
    target_compile_options(fpv_warnings INTERFACE -Wall -Wextra -Wpedantic -Wconversion -Wshadow)
    if(FPV_WARNINGS_AS_ERRORS)
        target_compile_options(fpv_warnings INTERFACE -Werror)
    endif()
endif()

add_subdirectory(core)
add_subdirectory(bridge)
add_subdirectory(apps)
if(FPV_BUILD_GDEXT)
    add_subdirectory(gdext)
endif()

if(FPV_BUILD_TESTS)
    enable_testing()
    add_subdirectory(tests)
endif()
