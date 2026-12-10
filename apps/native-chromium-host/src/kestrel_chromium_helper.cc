#include <cstring>
#include <iostream>
#include <string>

#if defined(_WIN32)
#include <windows.h>
#endif

#include "include/cef_app.h"
#if defined(__APPLE__)
#include "include/cef_sandbox_mac.h"
#include "include/wrapper/cef_library_loader.h"
#elif defined(_WIN32)
#include "include/cef_sandbox_win.h"
#endif
#include "kestrel_chromium_app.h"
#include "kestrel_cef_lifecycle.h"
#include "kestrel_native_sandbox_policy.h"

int main(int argc, char* argv[]) {
  argc = kestrel::EnforceNativeSandboxArguments(argc, argv);
  // A shipping Kestrel process does not use this escape hatch. It exists only
  // to diagnose local signing failures without misrepresenting them as a
  // production-ready browser process.
#if defined(__APPLE__)
  const bool no_sandbox =
      kestrel::NativeSandboxDisabledRequested(argc, argv);
  CefScopedSandboxContext sandbox_context;
  if (!no_sandbox && !sandbox_context.Initialize(argc, argv)) {
    std::cerr << "Kestrel Chromium helper could not initialize its sandbox."
              << std::endl;
    return 1;
  }
#endif

#if defined(__APPLE__)
  CefScopedLibraryLoader library_loader;
  if (!library_loader.LoadInHelper()) {
    std::cerr << "Kestrel Chromium helper could not load the bundled framework."
              << std::endl;
    return 1;
  }
#endif

  void* windows_sandbox_info = nullptr;
#if defined(_WIN32)
  const bool no_sandbox =
      kestrel::NativeSandboxDisabledRequested(argc, argv);
  CefScopedSandboxInfo sandbox_info;
  if (!no_sandbox) windows_sandbox_info = sandbox_info.sandbox_info();
#endif

#if defined(_WIN32)
  CefMainArgs main_args(GetModuleHandle(nullptr));
#else
  CefMainArgs main_args(argc, argv);
#endif
  bool extension_workbench = false;
  bool user_extensions_enabled = false;
  std::string trusted_shell_url;
  constexpr char kTrustedShellUrlPrefix[] = "--kestrel-trusted-shell-url=";
  for (int index = 1; index < argc; ++index) {
    if (std::strcmp(argv[index], "--kestrel-extension-workbench") == 0)
      extension_workbench = true;
    if (std::strcmp(argv[index], "--kestrel-user-extensions") == 0)
      user_extensions_enabled = true;
    if (std::strncmp(argv[index], kTrustedShellUrlPrefix,
                     sizeof(kTrustedShellUrlPrefix) - 1) == 0) {
      trusted_shell_url =
          argv[index] + sizeof(kTrustedShellUrlPrefix) - 1;
    }
  }
  CefRefPtr<KestrelChromiumApp> app(new KestrelChromiumApp(
      {}, extension_workbench, user_extensions_enabled, {}, {}, {}, {}, false,
      trusted_shell_url));
  return kestrel_cef_execute_process(&main_args,
                                     KestrelCefAppToCapi(app.get()),
                                     windows_sandbox_info);
}
