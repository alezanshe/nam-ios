cmake_minimum_required(VERSION 3.24)
project(NamIntegration LANGUAGES C CXX)
include(../cmake/NAMCore.cmake)
add_executable(nam_smoke ../Tests/DSP/NAMSmoke.cpp)
target_include_directories(nam_smoke PRIVATE ../Engine/DSP)
target_link_libraries(nam_smoke PRIVATE "$<LINK_LIBRARY:WHOLE_ARCHIVE,namcore>")

add_executable(nam_bench ../Tests/DSP/EngineBenchmark.cpp)
target_include_directories(nam_bench PRIVATE ../Engine/DSP)
target_link_libraries(nam_bench PRIVATE "$<LINK_LIBRARY:WHOLE_ARCHIVE,namcore>")
add_library(nam_bridge STATIC ../Engine/Bridge/NamEngine.cpp)
target_include_directories(nam_bridge PRIVATE ../Engine/DSP)
target_link_libraries(nam_bridge PRIVATE "$<LINK_LIBRARY:WHOLE_ARCHIVE,namcore>")

enable_testing()
add_executable(bridge_tests ../Tests/DSP/BridgeTests.cpp)
target_include_directories(bridge_tests PRIVATE ../Engine/Bridge)
target_link_libraries(bridge_tests PRIVATE nam_bridge)
add_test(NAME bridge_tests COMMAND bridge_tests)

if(NOT CMAKE_CROSSCOMPILING)
  add_executable(inference_tests ../Tests/DSP/InferenceTests.cpp)
  target_include_directories(inference_tests PRIVATE ../Engine/DSP)
  target_link_libraries(inference_tests PRIVATE "$<LINK_LIBRARY:WHOLE_ARCHIVE,namcore>")
  add_test(NAME inference_tests COMMAND inference_tests
    "${namcore_SOURCE_DIR}/example_models/wavenet.nam"
    "${namcore_SOURCE_DIR}/example_models/lstm.nam"
    "${namcore_SOURCE_DIR}/example_models/A2.nam"
    "${namcore_SOURCE_DIR}/example_models/wavenet_a2_feature_test.nam")
  set_tests_properties(inference_tests PROPERTIES TIMEOUT 180)
endif()
