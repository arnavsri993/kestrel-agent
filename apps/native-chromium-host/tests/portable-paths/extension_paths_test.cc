#include "kestrel_native_extension_paths.h"

#include <string>

int main() {
#if defined(_WIN32)
  if (!kestrel::native::IsAbsoluteExtensionPath(
          "C:\\Users\\Kestrel\\Extensions\\verified") ||
      !kestrel::native::IsAbsoluteExtensionPath(
          "\\\\server\\share\\Kestrel\\Extensions\\verified") ||
      kestrel::native::IsAbsoluteExtensionPath("\\relative\\extension")) {
    return 1;
  }
#else
  if (!kestrel::native::IsAbsoluteExtensionPath(
          "/tmp/kestrel/Extensions/verified") ||
      kestrel::native::IsAbsoluteExtensionPath(
          "C:\\Users\\Kestrel\\Extensions\\verified") ||
      kestrel::native::IsAbsoluteExtensionPath(
          "\\\\server\\share\\Kestrel\\Extensions\\verified")) {
    return 1;
  }
#endif

  if (kestrel::native::IsAbsoluteExtensionPath("relative/extension") ||
      kestrel::native::IsAbsoluteExtensionPath("/tmp/extension,other") ||
      kestrel::native::IsAbsoluteExtensionPath(
          std::string("/tmp/extension\0escape", 21)) ||
      kestrel::native::IsAbsoluteExtensionPath("/tmp/" + std::string(4092, 'x')) ||
      kestrel::native::HasReadableExtensionManifest("")) {
    return 1;
  }
  return 0;
}
