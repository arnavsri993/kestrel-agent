cmake_minimum_required(VERSION 3.21)
project(KestrelNativeCefPortability LANGUAGES CXX)

if(NOT DEFINED CEF_ROOT OR NOT EXISTS "${CEF_ROOT}/include/cef_app.h")
  message(FATAL_ERROR "CEF_ROOT must name the extracted pinned CEF distribution.")
endif()

set(KESTREL_RUST_STATIC_LIBRARIES
  KESTREL_RUST_HOST_ENTRY
  KESTREL_RUST_EXTERNAL_URL_POLICY
  KESTREL_RUST_CHROMIUM_STARTUP_POLICY
  KESTREL_RUST_CEF_LIFECYCLE
  KESTREL_RUST_PROFILE_RESERVATION
  KESTREL_RUST_BRIDGE_POLICY)
foreach(library IN LISTS KESTREL_RUST_STATIC_LIBRARIES)
  if(NOT DEFINED ${library} OR NOT EXISTS "${${library}}")
    message(FATAL_ERROR "${library} must name its built Rust static library.")
  endif()
endforeach()

set(NATIVE_HOST_SOURCE "${CMAKE_CURRENT_SOURCE_DIR}/../../src")
add_library(kestrel_native_cef_portability OBJECT
  "${NATIVE_HOST_SOURCE}/kestrel_bridge_query_handler.cc"
  "${NATIVE_HOST_SOURCE}/kestrel_cef_window_delegates.cc"
  "${NATIVE_HOST_SOURCE}/kestrel_chromium_helper.cc"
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

add_executable(kestrel_native_host_entry_link_probe
  "native_host_entry_link_probe.cc"
  "cef_lifecycle_stubs.cc")
target_compile_features(kestrel_native_host_entry_link_probe PRIVATE cxx_std_20)
target_compile_definitions(kestrel_native_host_entry_link_probe PRIVATE
  KESTREL_NATIVE_SHARED_RUST_ENTRY=1
  KESTREL_NATIVE_RELEASE_BUILD=1
  NOMINMAX)
target_include_directories(kestrel_native_host_entry_link_probe PRIVATE
  "${CEF_ROOT}"
  "${NATIVE_HOST_SOURCE}")
target_link_libraries(kestrel_native_host_entry_link_probe PRIVATE
  "${KESTREL_RUST_HOST_ENTRY}"
  "${KESTREL_RUST_EXTERNAL_URL_POLICY}"
  "${KESTREL_RUST_CHROMIUM_STARTUP_POLICY}"
  "${KESTREL_RUST_CEF_LIFECYCLE}"
  "${KESTREL_RUST_PROFILE_RESERVATION}"
  "${KESTREL_RUST_BRIDGE_POLICY}")

if(WIN32)
  # Rust std's Windows PAL imports the NT file and process primitives.
  target_link_libraries(kestrel_native_host_entry_link_probe PRIVATE
    bcrypt advapi32 userenv ws2_32 ntdll)
elseif(UNIX)
  find_package(Threads REQUIRED)
  target_link_libraries(kestrel_native_host_entry_link_probe PRIVATE
    Threads::Threads ${CMAKE_DL_LIBS} m rt util)
endif()

enable_testing()
add_test(NAME kestrel_native_host_entry_link_probe
  COMMAND kestrel_native_host_entry_link_probe)
