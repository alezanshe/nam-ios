include(FetchContent)
FetchContent_Declare(namcore
  GIT_REPOSITORY https://github.com/sdatkinson/NeuralAmpModelerCore.git
  GIT_TAG 98e6836298529c130241c3a54fc990a2c841f3ec
  GIT_SUBMODULES_RECURSE TRUE
  SOURCE_SUBDIR namios_unused_subdirectory
)
FetchContent_MakeAvailable(namcore)
file(GLOB_RECURSE NAM_SOURCES CONFIGURE_DEPENDS
  "${namcore_SOURCE_DIR}/NAM/*.cpp"
  "${namcore_SOURCE_DIR}/NAM/*.c")
add_library(namcore STATIC ${NAM_SOURCES})
target_compile_features(namcore PUBLIC cxx_std_20)
target_compile_definitions(namcore PUBLIC NAM_ENABLE_A2_FAST NAM_SAMPLE_FLOAT)
target_include_directories(namcore PUBLIC
  "${namcore_SOURCE_DIR}/NAM"
  "${namcore_SOURCE_DIR}/Dependencies/eigen"
  "${namcore_SOURCE_DIR}/Dependencies/nlohmann"
  "${namcore_SOURCE_DIR}/Dependencies/AudioDSPTools/dsp")
