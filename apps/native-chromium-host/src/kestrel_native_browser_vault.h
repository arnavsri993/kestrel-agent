#pragma once

#include "kestrel_local_vault.h"

#include <memory>
#include <string>
#include <vector>

struct NativeBrowserPassword {
  std::string id;
  std::string origin;
  std::string title;
  std::string username;
  std::string password;
  std::string created_at;
  std::string updated_at;
  std::string last_used_at;
};

// Profile-only browser data storage. Personal info and Kestrel-managed
// passwords use separate purpose-derived Secure Enclave profile keys.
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
  bool ReadPasswords(std::vector<NativeBrowserPassword>* passwords,
                     std::string* error) const;
  bool SavePassword(const NativeBrowserPassword& password,
                    std::string* error);
  bool RemovePassword(const std::string& id, std::string* error);

 private:
  std::shared_ptr<NativeLocalVaultCrypto> crypto_;
  std::string profile_root_;
  std::vector<unsigned char> autofill_key_;
  std::vector<unsigned char> password_key_;
  bool ready_ = false;
};
