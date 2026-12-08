#pragma once

#include <cstring>

#ifndef KESTREL_NATIVE_RELEASE_BUILD
#error "The native Chromium builder must select an explicit release policy."
#endif

namespace kestrel {

static_assert(KESTREL_NATIVE_RELEASE_BUILD == 0 ||
                  KESTREL_NATIVE_RELEASE_BUILD == 1,
              "The native Chromium release policy must be 0 or 1.");

inline bool IsNativeNoSandboxSwitch(const char* argument) {
  if (!argument) return false;
  constexpr const char* switches[] = {
      "--kestrel-allow-no-sandbox", "--no-sandbox"};
  for (const char* name : switches) {
    const auto length = std::strlen(name);
    if (std::strncmp(argument, name, length) == 0 &&
        (argument[length] == '\0' || argument[length] == '=')) {
      return true;
    }
  }
  return false;
}

inline bool NativeSandboxDisabledRequested(int argc, char* argv[]) {
#if KESTREL_NATIVE_RELEASE_BUILD
  (void)argc;
  (void)argv;
  return false;
#else
  for (int index = 1; index < argc; ++index) {
    if (argv[index] && IsNativeNoSandboxSwitch(argv[index])) return true;
  }
  return false;
#endif
}

inline int EnforceNativeSandboxArguments(int argc, char* argv[]) {
#if KESTREL_NATIVE_RELEASE_BUILD
  if (argc < 1 || !argv) return argc;
  int output = 1;
  for (int input = 1; input < argc; ++input) {
    if (IsNativeNoSandboxSwitch(argv[input])) continue;
    argv[output++] = argv[input];
  }
  argv[output] = nullptr;
  return output;
#else
  (void)argv;
  return argc;
#endif
}

template <typename CommandLine>
void EnforceNativeSandboxPolicy(CommandLine& command_line) {
#if KESTREL_NATIVE_RELEASE_BUILD
  command_line->RemoveSwitch("kestrel-allow-no-sandbox");
  command_line->RemoveSwitch("no-sandbox");
#else
  (void)command_line;
#endif
}

}  // namespace kestrel
