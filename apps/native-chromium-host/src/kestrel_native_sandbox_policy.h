#pragma once

#ifndef KESTREL_NATIVE_RELEASE_BUILD
#error "The native Chromium builder must select an explicit release policy."
#endif

static_assert(KESTREL_NATIVE_RELEASE_BUILD == 0 ||
                  KESTREL_NATIVE_RELEASE_BUILD == 1,
              "The native Chromium release policy must be 0 or 1.");

extern "C" int kestrel_native_sandbox_override_allowed(int release_build);
extern "C" int kestrel_native_sandbox_override_requested(
    int release_build, int argc, char* argv[]);
extern "C" int kestrel_native_filter_sandbox_arguments(
    int release_build, int* argc, char* argv[]);

namespace kestrel {

inline constexpr int kNativeReleaseBuild = KESTREL_NATIVE_RELEASE_BUILD;

inline bool NativeSandboxDisabledRequested(int argc, char* argv[]) {
  return kestrel_native_sandbox_override_requested(
             kNativeReleaseBuild, argc, argv) != 0;
}

inline int EnforceNativeSandboxArguments(int argc, char* argv[]) {
  kestrel_native_filter_sandbox_arguments(kNativeReleaseBuild, &argc, argv);
  return argc;
}

template <typename CommandLine>
void EnforceNativeSandboxPolicy(CommandLine& command_line) {
  if (kestrel_native_sandbox_override_allowed(kNativeReleaseBuild) != 1) {
    command_line->RemoveSwitch("kestrel-allow-no-sandbox");
    command_line->RemoveSwitch("no-sandbox");
  }
}

}  // namespace kestrel
