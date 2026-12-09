cmake_minimum_required(VERSION 3.21)
project(KestrelNativeCefPortability LANGUAGES CXX)

if(NOT DEFINED CEF_ROOT OR NOT EXISTS "${CEF_ROOT}/include/cef_app.h")
  message(FATAL_ERROR "CEF_ROOT must name the extracted pinned CEF distribution.")
endif()

set(NATIVE_HOST_SOURCE "${CMAKE_CURRENT_SOURCE_DIR}/../../src")
add_library(kestrel_native_cef_portability OBJECT
  "${NATIVE_HOST_SOURCE}/kestrel_bridge_query_handler.cc"
  "${NATIVE_HOST_SOURCE}/kestrel_cef_window_delegates.cc"
  "${NATIVE_HOST_SOURCE}/kestrel_chromium_app.cc")

target_compile_features(kestrel_native_cef_portability PRIVATE cxx_std_20)
target_compile_definitions(kestrel_native_cef_portability PRIVATE
  KESTREL_NATIVE_SHARED_RUST_ENTRY=1
  KESTREL_NATIVE_RELEASE_BUILD=0
  NOMINMAX)
target_include_directories(kestrel_native_cef_portability PRIVATE
  "${CEF_ROOT}"
  "${NATIVE_HOST_SOURCE}")

if(MSVC)
  target_compile_options(kestrel_native_cef_portability PRIVATE /W4)
else()
  target_compile_options(kestrel_native_cef_portability PRIVATE
    -Wall -Wextra -Werror
    -Wno-unused-parameter
    -Wno-missing-field-initializers)
endif()
