#ifndef KESTREL_NATIVE_EXTENSION_PATHS_H_
#define KESTREL_NATIVE_EXTENSION_PATHS_H_
#pragma once

#include <filesystem>
#include <fstream>
#include <string>

namespace kestrel::native {

inline std::filesystem::path ExtensionPathFromUtf8(const std::string& value) {
  std::u8string encoded;
  encoded.reserve(value.size());
  for (const unsigned char byte : value) {
    encoded.push_back(static_cast<char8_t>(byte));
  }
  return std::filesystem::path(encoded);
}

inline std::filesystem::path PersistedExtensionPathsFileFromUtf8(
    const std::string& profile_root) {
  if (profile_root.empty() || profile_root.size() > 32767 ||
      profile_root.find('\0') != std::string::npos) {
    return {};
  }
  try {
    const std::filesystem::path profile_path =
        ExtensionPathFromUtf8(profile_root);
    if (!profile_path.is_absolute()) return {};
    return profile_path / "browser-extensions" /
           "chromium-load-paths.json";
  } catch (const std::filesystem::filesystem_error&) {
    return {};
  }
}

inline bool IsAbsoluteExtensionPath(const std::string& value) {
  if (value.empty() || value.size() > 4096 ||
      value.find('\0') != std::string::npos ||
      value.find(',') != std::string::npos) {
    return false;
  }
  try {
    return ExtensionPathFromUtf8(value).is_absolute();
  } catch (const std::filesystem::filesystem_error&) {
    return false;
  }
}

inline bool HasReadableExtensionManifest(const std::string& value) {
  if (!IsAbsoluteExtensionPath(value)) return false;
  try {
    std::ifstream manifest(ExtensionPathFromUtf8(value) / "manifest.json",
                           std::ios::binary);
    return manifest.good();
  } catch (const std::filesystem::filesystem_error&) {
    return false;
  }
}

}  // namespace kestrel::native

#endif  // KESTREL_NATIVE_EXTENSION_PATHS_H_
