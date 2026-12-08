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

int main(int argc, char* argv[]) {
  const int original_argc = argc;
  argc = kestrel::EnforceNativeSandboxArguments(argc, argv);
#if KESTREL_NATIVE_RELEASE_BUILD
  if (argc != original_argc - 2 ||
      std::string(argv[1]) != "--kestrel-profile=/tmp/profile" ||
      argv[2] != nullptr) {
    return 1;
  }
  if (kestrel::NativeSandboxDisabledRequested(argc, argv)) return 2;
#else
  if (argc != original_argc ||
      !kestrel::NativeSandboxDisabledRequested(argc, argv)) {
    return 3;
  }
#endif

  SwitchSet switches;
  switches.switches.insert("kestrel-allow-no-sandbox");
  switches.switches.insert("no-sandbox");
  auto command_line = &switches;
  kestrel::EnforceNativeSandboxPolicy(command_line);
#if KESTREL_NATIVE_RELEASE_BUILD
  if (switches.HasSwitch("kestrel-allow-no-sandbox") ||
      switches.HasSwitch("no-sandbox")) {
    return 4;
  }
#else
  if (!switches.HasSwitch("kestrel-allow-no-sandbox") ||
      !switches.HasSwitch("no-sandbox")) {
    return 5;
  }
#endif
  return 0;
}
