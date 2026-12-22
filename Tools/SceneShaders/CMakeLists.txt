# The core's scene shaders compiled as the main node compiles them, for the app's drawing tests; nothing here ships in the app.
cmake_minimum_required(VERSION 3.28)
project(SceneShaders LANGUAGES C CXX)
set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

foreach(option DV_BUILD_TESTS DV_BUILD_BENCH DV_BUILD_BOARD_PROCESS DV_BUILD_QUIC)
  set(${option} OFF CACHE BOOL "" FORCE)
endforeach()
set(DV_CORE_DIR ${CMAKE_CURRENT_SOURCE_DIR}/../../Vendor/DaVinci)
add_subdirectory(${DV_CORE_DIR} davinci EXCLUDE_FROM_ALL)

add_executable(scene-shaders main.cpp)
target_link_libraries(scene-shaders PRIVATE dv_shader_compiler)
target_compile_definitions(scene-shaders PRIVATE DV_SHADERS_DIR="${DV_CORE_DIR}/shaders" DV_HARFBUZZ_DIR="${DV_CORE_DIR}/third_party/harfbuzz/src")
