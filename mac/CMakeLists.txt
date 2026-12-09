cmake_minimum_required(VERSION 3.22.1)
project(gamesub_mac LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
if(NOT APPLE)
    message(FATAL_ERROR "The Mac host requires macOS and Apple Accelerate")
endif()

find_package(SQLite3 REQUIRED)
find_package(ZLIB REQUIRED)
find_library(ACCELERATE Accelerate REQUIRED)
set(core_dir "${CMAKE_CURRENT_SOURCE_DIR}/../app/src/main/cpp")
add_subdirectory("${core_dir}" engine EXCLUDE_FROM_ALL)
target_compile_definitions(gamesub_core PUBLIC GAMESUB_APPLE_ACCELERATE=1)
target_link_libraries(gamesub_core PUBLIC "${ACCELERATE}")

add_executable(recognize recognize.cpp)
target_include_directories(recognize PRIVATE "${core_dir}" ${SQLite3_INCLUDE_DIRS})
target_link_libraries(recognize PRIVATE gamesub_core ${SQLite3_LIBRARIES})

include(CTest)
if(BUILD_TESTING)
    find_package(Python3 3.9 REQUIRED COMPONENTS Interpreter)
    add_custom_target(mac_test_tools ALL DEPENDS test_engine)
    add_test(NAME recognize_pcm COMMAND Python3::Interpreter
        "${CMAKE_CURRENT_SOURCE_DIR}/test_recognize.py"
        $<TARGET_FILE:recognize> $<TARGET_FILE:test_engine>)
    add_executable(test_police_fft test_police_fft.cpp)
    target_include_directories(test_police_fft PRIVATE "${core_dir}")
    target_link_libraries(test_police_fft PRIVATE gamesub_core)
    add_test(NAME police_fft COMMAND test_police_fft)
endif()
