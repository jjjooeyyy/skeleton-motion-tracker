cmake_minimum_required(VERSION 3.16)
project(SkeletonMotionTracker LANGUAGES CXX)

add_library(tracker-core STATIC
    Sources/TrackerCore/TrackerCore.cpp
    Sources/TrackerCore/ActivityDetector.cpp
    Sources/TrackerCore/RepCounter.cpp
)
target_include_directories(tracker-core PUBLIC Sources/TrackerCore/include)
target_compile_features(tracker-core PUBLIC cxx_std_17)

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
