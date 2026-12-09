#include "kestrel_native_extension_paths.h"
#include "kestrel_native_window_layout.h"

#include <chrono>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <string>

namespace {

static_assert(KESTREL_NATIVE_WINDOW_ORIGIN_TOP_LEFT == 0);
static_assert(KESTREL_NATIVE_WINDOW_ORIGIN_BOTTOM_LEFT == 1);

int Fail(int code, const char* message) {
  std::cerr << "native extension path test failed: " << message << '\n';
  return code;
}

std::string PathToUtf8(const std::filesystem::path& path) {
  const std::u8string value = path.u8string();
  return std::string(reinterpret_cast<const char*>(value.data()), value.size());
}

}  // namespace

int main() {
#if defined(_WIN32)
  if (!kestrel::native::IsAbsoluteExtensionPath(
          "C:\\Users\\Kestrel\\Extensions\\verified") ||
      !kestrel::native::IsAbsoluteExtensionPath(
          "\\\\server\\share\\Kestrel\\Extensions\\verified") ||
      kestrel::native::IsAbsoluteExtensionPath("\\relative\\extension")) {
    return Fail(1, "absolute path policy");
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

  std::error_code filesystem_error;
  const std::string unique_name =
      "kestrel-extension-path-test-" +
      std::to_string(std::chrono::steady_clock::now().time_since_epoch().count()) +
      "-\xE2\x98\x83";
  const std::filesystem::path extension_directory =
      std::filesystem::temp_directory_path() /
      kestrel::native::ExtensionPathFromUtf8(unique_name);
  if (!std::filesystem::create_directory(extension_directory, filesystem_error) ||
      filesystem_error) {
    return Fail(2, "create Unicode profile directory");
  }

  if (kestrel::native::HasReadableExtensionManifest(
          PathToUtf8(extension_directory))) {
    std::filesystem::remove_all(extension_directory, filesystem_error);
    return Fail(3, "manifest unexpectedly exists");
  }
  {
    std::ofstream manifest(extension_directory / "manifest.json",
                           std::ios::binary);
    manifest << "{\"manifest_version\":3}";
    if (!manifest.good()) {
      std::filesystem::remove_all(extension_directory, filesystem_error);
      return Fail(4, "write Unicode manifest");
    }
  }
  if (!kestrel::native::HasReadableExtensionManifest(
          PathToUtf8(extension_directory))) {
    std::filesystem::remove_all(extension_directory, filesystem_error);
    return Fail(5, "read Unicode manifest");
  }

  const std::filesystem::path extension_store =
      kestrel::native::PersistedExtensionPathsFileFromUtf8(
          PathToUtf8(extension_directory));
  if (extension_store.empty() || !extension_store.is_absolute() ||
      extension_store.filename() != "chromium-load-paths.json" ||
      extension_store.parent_path().filename() != "browser-extensions" ||
      !kestrel::native::PersistedExtensionPathsFileFromUtf8(
           "relative/profile")
           .empty()) {
    std::filesystem::remove_all(extension_directory, filesystem_error);
    return Fail(6, "construct persisted extension store path");
  }
  std::filesystem::create_directories(extension_store.parent_path(),
                                      filesystem_error);
  if (filesystem_error) {
    std::filesystem::remove_all(extension_directory, filesystem_error);
    return Fail(7, "create persisted extension store directory");
  }
  {
    std::ofstream store(extension_store, std::ios::binary);
    store << "{\"version\":1,\"extensions\":[]}";
    if (!store.good()) {
      std::filesystem::remove_all(extension_directory, filesystem_error);
      return Fail(8, "write persisted extension store");
    }
  }
  std::ifstream store_readback(extension_store,
                               std::ios::binary | std::ios::ate);
  if (!store_readback.good() || store_readback.tellg() <= 0) {
    store_readback.close();
    std::filesystem::remove_all(extension_directory, filesystem_error);
    return Fail(9, "read persisted extension store");
  }
  store_readback.close();
  std::filesystem::remove_all(extension_directory, filesystem_error);
  if (filesystem_error) return Fail(10, "remove temporary profile directory");
  return 0;
}
