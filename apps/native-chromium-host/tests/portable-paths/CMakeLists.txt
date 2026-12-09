cmake_minimum_required(VERSION 3.21)
project(KestrelNativePortablePathTests LANGUAGES CXX)

enable_testing()

add_executable(native_extension_paths_test extension_paths_test.cc)
target_compile_features(native_extension_paths_test PRIVATE cxx_std_20)
target_include_directories(
  native_extension_paths_test
  PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}/../../src")

add_test(NAME native_extension_paths_test COMMAND native_extension_paths_test)
