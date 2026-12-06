#pragma once

#include "kestrel_local_vault.h"

#include <memory>
#include <string>
#include <vector>

// Profile-only browser personal-info storage. Password entries use Chromium's
// encrypted device store; Kestrel form data is separately authenticated and
// encrypted with a purpose-derived Secure Enclave profile key.
class NativeBrowserVault {
 public:
  explicit NativeBrowserVault(
      std::shared_ptr<NativeLocalVaultCrypto> crypto = nullptr);
  ~NativeBrowserVault();

  NativeBrowserVault(const NativeBrowserVault&) = delete;
  NativeBrowserVault& operator=(const NativeBrowserVault&) = delete;

  // Does not create or repair a profile vault. Native Chromium startup must
  // already have established the Secure Enclave-backed profile key.
  bool Open(const std::string& canonical_profile_root, std::string* error);
  bool ReadAutofillProfile(std::string* json, std::string* error) const;
  bool SaveAutofillProfile(const std::string& json, std::string* error);
  bool RemoveAutofillProfile(std::string* error);

 private:
  std::shared_ptr<NativeLocalVaultCrypto> crypto_;
  std::string profile_root_;
  std::vector<unsigned char> key_;
  bool ready_ = false;
};
