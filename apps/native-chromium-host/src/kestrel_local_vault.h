#pragma once

#include <memory>
#include <string>
#include <vector>

// Real profiles always use the Secure Enclave implementation. An explicitly
// marked disposable development profile may inject software crypto for smoke
// tests; that path is not available to release builds.
class NativeLocalVaultCrypto {
 public:
  virtual ~NativeLocalVaultCrypto() = default;
  virtual bool Seal(const std::string& context,
                    const std::vector<unsigned char>& master,
                    std::vector<unsigned char>* envelope) = 0;
  virtual bool Open(const std::string& context,
                    const std::vector<unsigned char>& envelope,
                    std::vector<unsigned char>* master) = 0;
  virtual bool Derive(const std::string& context,
                      const std::vector<unsigned char>& master,
                      const std::string& purpose,
                      std::vector<unsigned char>* key) = 0;
};

class NativeLocalVault {
 public:
  explicit NativeLocalVault(std::shared_ptr<NativeLocalVaultCrypto> crypto = nullptr);
  // The caller must establish that this is a genuinely fresh profile before
  // allow_create=true. Missing, damaged, inaccessible or moved vaults never
  // cause key replacement. Set allow_disposable_test_profile only after the
  // development host has independently validated the marked temp profile.
  // Real device-bound vaults are not portable backups.
  bool GetKey(const std::string& canonical_profile_root,
              const std::string& purpose, bool allow_create,
              std::vector<unsigned char>* key, std::string* error,
              bool allow_disposable_test_profile = false);

 private:
  std::shared_ptr<NativeLocalVaultCrypto> crypto_;
};
