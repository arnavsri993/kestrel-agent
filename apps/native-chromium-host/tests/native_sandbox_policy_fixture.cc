#include <set>
#include <string>

#include "../src/kestrel_native_sandbox_policy.h"

class SwitchSet {
 public:
  bool HasSwitch(const std::string& name) const {
    return switches.find(name) != switches.end();
  }
  void RemoveSwitch(const std::string& name) { switches.erase(name); }

  std::set<std::string> switches;
};

int main() {
  char program[] = "Kestrel";
  char kestrel_override[] = "--kestrel-allow-no-sandbox";
  char kestrel_override_with_value[] = "--kestrel-allow-no-sandbox=1";
  char chromium_override[] = "--no-sandbox";
  char chromium_override_with_value[] = "--no-sandbox=1";
  char safe_argument[] = "--kestrel-durable-profile";
  char* empty_argv[] = {program, nullptr};
  char* kestrel_argv[] = {program, kestrel_override, nullptr};
  char* chromium_argv[] = {program, chromium_override, nullptr};
  char* chromium_value_argv[] = {program, chromium_override_with_value,
                                 nullptr};

  if (kestrel::NativeSandboxDisabledRequested(1, empty_argv)) return 1;
#if KESTREL_NATIVE_RELEASE_BUILD
  if (kestrel::NativeSandboxDisabledRequested(2, kestrel_argv) ||
      kestrel::NativeSandboxDisabledRequested(2, chromium_argv) ||
      kestrel::NativeSandboxDisabledRequested(2, chromium_value_argv)) return 2;
#else
  if (!kestrel::NativeSandboxDisabledRequested(2, kestrel_argv) ||
      !kestrel::NativeSandboxDisabledRequested(2, chromium_argv) ||
      !kestrel::NativeSandboxDisabledRequested(2, chromium_value_argv)) return 3;
#endif

  char* mixed_argv[] = {program, kestrel_override, safe_argument,
                        kestrel_override_with_value,
                        chromium_override_with_value, nullptr};
  const int filtered_argc = kestrel::EnforceNativeSandboxArguments(
      5, mixed_argv);
#if KESTREL_NATIVE_RELEASE_BUILD
  if (filtered_argc != 2 || mixed_argv[1] != safe_argument ||
      mixed_argv[2] != nullptr) return 4;
#else
  if (filtered_argc != 5 || mixed_argv[1] != kestrel_override ||
      mixed_argv[2] != safe_argument ||
      mixed_argv[3] != kestrel_override_with_value ||
      mixed_argv[4] != chromium_override_with_value) return 5;
#endif

  SwitchSet switches;
  switches.switches.insert("kestrel-allow-no-sandbox");
  switches.switches.insert("no-sandbox");
  auto command_line = &switches;
  kestrel::EnforceNativeSandboxPolicy(command_line);
#if KESTREL_NATIVE_RELEASE_BUILD
  if (switches.HasSwitch("kestrel-allow-no-sandbox") ||
      switches.HasSwitch("no-sandbox")) return 6;
#else
  if (!switches.HasSwitch("kestrel-allow-no-sandbox") ||
      !switches.HasSwitch("no-sandbox")) return 7;
#endif
  return 0;
}
