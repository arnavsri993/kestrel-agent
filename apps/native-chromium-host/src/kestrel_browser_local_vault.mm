#import <Foundation/Foundation.h>
#include "kestrel_browser_local_vault.h"
#include "kestrel_local_vault.h"
#include <CommonCrypto/CommonHMAC.h>
#include <array>
#include <cstring>
#include <dlfcn.h>
#include <fcntl.h>
#include <limits.h>
#include <sys/stat.h>
#include <unistd.h>
#include <utility>

#ifndef KESTREL_NATIVE_RELEASE_BUILD
#error "Select an explicit native build policy."
#endif

namespace {
struct LoadedVaultApi {
  using Version = unsigned int (*)();
  using Configure = int (*)(unsigned char*, size_t);
  void* library = nullptr;
  Version version = nullptr;
  Configure configure = nullptr;
  LoadedVaultApi() {
    // CEF's wrapper deliberately uses RTLD_LOCAL|RTLD_FIRST. RTLD_DEFAULT
    // cannot reliably see its exports and could select an unrelated symbol.
    NSString* binary = [NSBundle.mainBundle.privateFrameworksPath
        stringByAppendingPathComponent:@"Chromium Embedded Framework.framework/Chromium Embedded Framework"];
    std::array<char, PATH_MAX> canonical {};
    if (!binary || !realpath(binary.fileSystemRepresentation, canonical.data())) return;
    library = dlopen(canonical.data(), RTLD_NOLOAD | RTLD_LAZY | RTLD_LOCAL | RTLD_FIRST);
    if (!library) return;
    version = reinterpret_cast<Version>(dlsym(library, "cef_kestrel_vault_api_version"));
    configure = reinterpret_cast<Configure>(dlsym(library, "cef_kestrel_vault_configure"));
  }
  ~LoadedVaultApi() { if (library) dlclose(library); }
};
bool DisposableProfile(const std::string& profile) {
#if KESTREL_NATIVE_RELEASE_BUILD
  (void)profile;
  return false;
#else
  struct stat profile_info {};
  std::array<char, PATH_MAX> resolved_profile {};
  if (profile.empty() || profile.front() != '/' ||
      !realpath(profile.c_str(), resolved_profile.data()) ||
      profile != resolved_profile.data() || lstat(profile.c_str(), &profile_info) != 0 ||
      !S_ISDIR(profile_info.st_mode) || profile_info.st_uid != getuid() ||
      (profile_info.st_mode & 0077) != 0) return false;
  NSString* identifier = NSBundle.mainBundle.bundleIdentifier;
  if (![identifier isEqualToString:@"com.kestrel.native-chromium-host.dev"] &&
      ![identifier isEqualToString:@"com.kestrel.desktop.dev"]) return false;
  std::array<char, PATH_MAX> temp {}, canonical {};
  if (!confstr(_CS_DARWIN_USER_TEMP_DIR, temp.data(), temp.size()) ||
      !realpath(temp.data(), canonical.data()) ||
      profile.rfind(std::string(canonical.data()) + "/", 0) != 0) return false;
  const std::string path = profile + "/.kestrel-native-test-profile-v1";
  const int fd = open(path.c_str(), O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK);
  if (fd < 0) return false;
  struct stat info {}; std::array<char, 24> value {};
  const ssize_t size = read(fd, value.data(), value.size());
  const bool valid = fstat(fd, &info) == 0 && S_ISREG(info.st_mode) &&
      info.st_uid == getuid() && info.st_nlink == 1 &&
      (info.st_mode & 0777) == 0600 && info.st_size == 23 && size == 23 &&
      memcmp(value.data(), "native-test-profile-v1\n", 23) == 0;
  close(fd);
  return valid;
#endif
}

void ClearKey(std::vector<unsigned char>* key) {
  if (!key || key->empty()) return;
  volatile unsigned char* data = key->data();
  for (size_t n = key->size(); n; --n) *data++ = 0;
  key->clear();
}

#if !KESTREL_NATIVE_RELEASE_BUILD
// The stock-CEF smoke profile contains generated data only and lives under a
// private temporary directory. Keep its master readable only in this explicit
// development path; this software envelope is not production key protection.
class DisposableTestCrypto final : public NativeLocalVaultCrypto {
 public:
  bool Seal(const std::string&, const std::vector<unsigned char>& master,
            std::vector<unsigned char>* envelope) override {
    if (!envelope || master.size() != 32) return false;
    *envelope = {'K', 'T', 'T', 'V'};
    envelope->insert(envelope->end(), master.begin(), master.end());
    return true;
  }
  bool Open(const std::string&, const std::vector<unsigned char>& envelope,
            std::vector<unsigned char>* master) override {
    if (!master || envelope.size() != 36 || envelope[0] != 'K' ||
        envelope[1] != 'T' || envelope[2] != 'T' || envelope[3] != 'V')
      return false;
    master->assign(envelope.begin() + 4, envelope.end());
    return true;
  }
  bool Derive(const std::string& context,
              const std::vector<unsigned char>& master,
              const std::string& purpose,
              std::vector<unsigned char>* key) override {
    if (!key || master.size() != 32 || purpose.empty()) return false;
    std::string input = context;
    input.push_back('\0');
    input.append(purpose);
    key->resize(32);
    CCHmac(kCCHmacAlgSHA256, master.data(), master.size(), input.data(),
           input.size(), key->data());
    return true;
  }
};
#endif

bool ConfigureNativeBrowserLocalVaultImpl(
    const std::string& profile, bool disposable_test, std::string* error,
    std::shared_ptr<NativeLocalVaultCrypto> test_crypto,
    std::shared_ptr<NativeLocalVaultCrypto>* disposable_test_crypto_out) {
  (void)test_crypto;
  if (disposable_test_crypto_out) disposable_test_crypto_out->reset();
  LoadedVaultApi api;
  if (disposable_test) {
    if (api.library && !api.version && !api.configure &&
        DisposableProfile(profile)) {
      // Stock CEF uses mock Chromium storage in this explicitly disposable
      // mode, but Kestrel's password and form-info store still needs its own
      // protected profile key. Provision it only after validating the private
      // temp-profile marker; existing or damaged profiles fail closed.
#if KESTREL_NATIVE_RELEASE_BUILD
      if (error) *error = "Mock browser storage is restricted to marked disposable development profiles.";
      return false;
#else
      if (!test_crypto) test_crypto = std::make_shared<DisposableTestCrypto>();
      NativeLocalVault vault(test_crypto);
      std::vector<unsigned char> key;
      const bool ready = vault.GetKey(
          profile, "browser-autofill-vault/v1", true, &key, error, true);
      ClearKey(&key);
      if (ready && disposable_test_crypto_out)
        *disposable_test_crypto_out = std::move(test_crypto);
      return ready;
#endif
    }
    if (api.version || api.configure) {
      if (error) *error = "This vault-enabled engine requires a fresh production-vault profile. Mock storage is unsupported.";
      return false;
    }
    if (error) *error = "Mock browser storage is restricted to marked disposable development profiles.";
    return false;
  }
  if (!api.version || !api.configure || api.version() != 1) {
    if (error) *error = "This Chromium engine does not support Kestrel's local vault. A vault-enabled engine build is required; existing profiles were preserved.";
    return false;
  }
  // The shared vault enforces a conservative empty-profile allowlist before
  // creation. Absence of Default/Local State alone never means a fresh profile.
  NativeLocalVault vault; std::vector<unsigned char> key;
  if (!vault.GetKey(profile, "chromium-oscrypt/v1", true, &key, error)) return false;
  const bool configured = key.size() == 32 && api.configure(key.data(), key.size()) == 1;
  ClearKey(&key);
  if (!configured && error) *error = "Chromium rejected local-vault initialization; existing data was preserved.";
  return configured;
}
}

bool ConfigureNativeBrowserLocalVault(const std::string& profile,
                                     bool disposable_test, std::string* error,
                                     std::shared_ptr<NativeLocalVaultCrypto>* disposable_test_crypto) {
  return ConfigureNativeBrowserLocalVaultImpl(profile, disposable_test,
                                                error, nullptr,
                                                disposable_test_crypto);
}

#if defined(KESTREL_NATIVE_BROWSER_LOCAL_VAULT_TESTING)
bool ConfigureNativeBrowserLocalVaultForTesting(
    const std::string& profile, bool disposable_test,
    std::shared_ptr<NativeLocalVaultCrypto> crypto, std::string* error) {
  return ConfigureNativeBrowserLocalVaultImpl(profile, disposable_test,
                                                error, std::move(crypto), nullptr);
}
#endif
