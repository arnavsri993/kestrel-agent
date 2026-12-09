#ifndef KESTREL_NATIVE_LAUNCH_POLICY_H_
#define KESTREL_NATIVE_LAUNCH_POLICY_H_
#pragma once

#include <cstdint>
#include <string_view>

enum KestrelNativeLaunchMode : uint32_t {
  kKestrelNativeLaunchLegacy = 0,
  kKestrelNativeLaunchExplicitDesktop = 1,
  kKestrelNativeLaunchDefaultShell = 2,
};

extern "C" {
#if defined(KESTREL_NATIVE_SHARED_RUST_ENTRY)
uint32_t kestrel_native_host_launch_mode(int argc, char* argv[]);
#define kestrel_native_launch_mode kestrel_native_host_launch_mode
#else
inline uint32_t kestrel_native_launch_mode(int argc, char* argv[]) {
  bool explicit_desktop = false;
  bool legacy_selector = false;
  for (int index = 1; index < argc; ++index) {
    if (!argv[index]) continue;
    const std::string_view argument(argv[index]);
    if (argument == "--kestrel-chromium-desktop")
      explicit_desktop = true;
    if (argument.starts_with("--kestrel-")) legacy_selector = true;
  }
  if (explicit_desktop) return kKestrelNativeLaunchExplicitDesktop;
  return legacy_selector ? kKestrelNativeLaunchLegacy
                         : kKestrelNativeLaunchDefaultShell;
}
#endif
}

#endif  // KESTREL_NATIVE_LAUNCH_POLICY_H_
