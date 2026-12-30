cmake_minimum_required(VERSION 3.16)
project(SkeletonMotionTracker VERSION 0.2.0 LANGUAGES CXX)

option(TRACKER_BUILD_SHARED "Build shared tracker_core_ffi library for Python/C FFI" OFF)

add_library(tracker-core STATIC
    Sources/TrackerCore/TrackerCore.cpp
    Sources/TrackerCore/ActivityDetector.cpp
    Sources/TrackerCore/RepCounter.cpp
    Sources/TrackerCore/Kinematics.cpp
)
target_include_directories(tracker-core PUBLIC Sources/TrackerCore/include)
target_compile_features(tracker-core PUBLIC cxx_std_17)

if(TRACKER_BUILD_SHARED)
    set_target_properties(tracker-core PROPERTIES POSITION_INDEPENDENT_CODE ON)
    add_library(tracker-core-ffi SHARED bindings/c_abi/tracker_ffi.cpp)
    target_include_directories(tracker-core-ffi PUBLIC bindings/c_abi)
    target_link_libraries(tracker-core-ffi PRIVATE tracker-core)
    target_compile_features(tracker-core-ffi PUBLIC cxx_std_17)
    set_target_properties(tracker-core-ffi PROPERTIES OUTPUT_NAME tracker_core_ffi)
endif()

add_executable(tracker-replay Tests/Replay.cpp)
target_link_libraries(tracker-replay PRIVATE tracker-core)

enable_testing()
add_test(NAME tracker-replay
         COMMAND tracker-replay "${CMAKE_CURRENT_SOURCE_DIR}/Tests/TrackerTests/replay.txt")

add_executable(tracker-synthetic Tests/SyntheticBaseline.cpp)
target_link_libraries(tracker-synthetic PRIVATE tracker-core)
add_test(NAME tracker-synthetic COMMAND tracker-synthetic)

add_executable(tracker-activity Tests/ActivityDetector.cpp)
target_link_libraries(tracker-activity PRIVATE tracker-core)
add_test(NAME tracker-activity
         COMMAND tracker-activity "${CMAKE_CURRENT_SOURCE_DIR}/Tools/TrackerWeb")

add_executable(tracker-rep-counter Tests/RepCounter.cpp)
target_link_libraries(tracker-rep-counter PRIVATE tracker-core)
add_test(NAME tracker-rep-counter
         COMMAND tracker-rep-counter "${CMAKE_CURRENT_SOURCE_DIR}/Tools/TrackerWeb")

add_executable(tracker-kinematics Tests/Kinematics.cpp)
target_link_libraries(tracker-kinematics PRIVATE tracker-core)
add_test(NAME tracker-kinematics
         COMMAND tracker-kinematics "${CMAKE_CURRENT_SOURCE_DIR}/Tools/TrackerWeb")
