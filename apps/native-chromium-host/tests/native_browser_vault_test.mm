#include "../src/kestrel_native_browser_vault.h"
#include "../src/kestrel_local_vault_crypto.h"

#include <sys/stat.h>
#include <unistd.h>

#include <filesystem>
#include <fstream>
#include <iostream>
#include <memory>
#include <string>
#include <vector>

namespace fs = std::filesystem;
#define CHECK(value) do { if (!(value)) { std::cerr << "browser vault fixture failed line " << __LINE__ << '\n'; return 1; } } while (0)

class FixtureCrypto final : public NativeLocalVaultCrypto {
 public:
  bool Seal(const std::string&, const std::vector<unsigned char>& master,
            std::vector<unsigned char>* out) override {
    *out = {0x42};
    out->insert(out->end(), master.begin(), master.end());
    return true;
  }
  bool Open(const std::string&, const std::vector<unsigned char>& envelope,
            std::vector<unsigned char>* out) override {
    if (envelope.size() != 33 || envelope[0] != 0x42) return false;
    out->assign(envelope.begin() + 1, envelope.end());
    return true;
  }
  bool Derive(const std::string& context,
              const std::vector<unsigned char>& master,
              const std::string& purpose,
              std::vector<unsigned char>* out) override {
    if (master.size() != 32 ||
        (purpose != "native-core-database/v1" &&
         purpose != "chromium-oscrypt/v1" &&
         purpose != "browser-autofill-vault/v1")) return false;
    *out = master;
    for (size_t index = 0; index < context.size(); ++index)
      (*out)[index % out->size()] ^= static_cast<unsigned char>(context[index]);
    for (size_t index = 0; index < purpose.size(); ++index)
      (*out)[index % out->size()] ^= static_cast<unsigned char>(purpose[index]);
    return true;
  }
};

static bool ReadFile(const fs::path& path, std::vector<unsigned char>* bytes) {
  std::ifstream stream(path, std::ios::binary);
  if (!stream) return false;
  bytes->assign(std::istreambuf_iterator<char>(stream), {});
  return stream.eof() || stream.good();
}

static bool WriteFile(const fs::path& path,
                      const std::vector<unsigned char>& bytes) {
  std::ofstream stream(path, std::ios::binary | std::ios::trunc);
  if (!stream) return false;
  stream.write(reinterpret_cast<const char*>(bytes.data()), bytes.size());
  stream.close();
  return stream.good() && chmod(path.c_str(), 0600) == 0;
}

int main(int argc, char** argv) {
  CHECK(argc == 2);
  const fs::path profile = fs::path(argv[1]) / "profile";
  CHECK(fs::create_directory(profile));
  CHECK(chmod(profile.c_str(), 0700) == 0);
  const auto crypto = std::make_shared<FixtureCrypto>();
  NativeLocalVault local_vault(crypto);
  std::vector<unsigned char> key;
  std::string error;
  CHECK(local_vault.GetKey(profile.string(), "browser-autofill-vault/v1",
                           true, &key, &error));
  CHECK(key.size() == 32);

  NativeBrowserVault vault(crypto);
  CHECK(vault.Open(profile.string(), &error));
  std::string stored;
  CHECK(vault.ReadAutofillProfile(&stored, &error) && stored == "{}");
  const std::string fixture =
      R"JSON({"name":"Fixture Person","email":"fixtureperson@example.test"})JSON";
  CHECK(vault.SaveAutofillProfile(fixture, &error));
  CHECK(vault.ReadAutofillProfile(&stored, &error) && stored == fixture);
  const fs::path vault_dir = profile / "secure" / "browser-vault";
  const fs::path profile_file = vault_dir / "autofill-profile.v1";
  struct stat info {};
  CHECK(lstat(profile_file.c_str(), &info) == 0 && S_ISREG(info.st_mode));
  CHECK(info.st_uid == getuid() && info.st_nlink == 1 &&
        (info.st_mode & 0777) == 0600);
  std::vector<unsigned char> original;
  CHECK(ReadFile(profile_file, &original));
  const std::string ciphertext(original.begin(), original.end());
  CHECK(ciphertext.find("Fixture Person") == std::string::npos);
  CHECK(ciphertext.find("fixtureperson@example.test") == std::string::npos);

  std::vector<unsigned char> tampered = original;
  tampered.back() ^= 0x01;
  CHECK(WriteFile(profile_file, tampered));
  stored = "must be cleared";
  CHECK(!vault.ReadAutofillProfile(&stored, &error) && stored.empty());
  CHECK(!vault.SaveAutofillProfile(fixture, &error));
  std::vector<unsigned char> after_refused_save;
  CHECK(ReadFile(profile_file, &after_refused_save) &&
        after_refused_save == tampered);

  CHECK(WriteFile(profile_file, original));
  CHECK(vault.RemoveAutofillProfile(&error));
  CHECK(vault.ReadAutofillProfile(&stored, &error) && stored == "{}");
  CHECK(!fs::exists(profile_file));

  const fs::path target = profile / "external-target";
  const std::vector<unsigned char> target_bytes = {'p', 'r', 'e', 's', 'e', 'r', 'v', 'e', 'd'};
  CHECK(WriteFile(target, target_bytes));
  CHECK(symlink(target.c_str(), profile_file.c_str()) == 0);
  CHECK(!vault.ReadAutofillProfile(&stored, &error));
  CHECK(!vault.SaveAutofillProfile(fixture, &error));
  CHECK(!vault.RemoveAutofillProfile(&error));
  std::vector<unsigned char> after_symlink;
  CHECK(ReadFile(target, &after_symlink) && after_symlink == target_bytes);
  CHECK(unlink(profile_file.c_str()) == 0);

  const fs::path missing_profile = fs::path(argv[1]) / "missing-profile";
  CHECK(fs::create_directory(missing_profile));
  CHECK(chmod(missing_profile.c_str(), 0700) == 0);
  NativeBrowserVault missing_vault(crypto);
  CHECK(!missing_vault.Open(missing_profile.string(), &error));
  CHECK(fs::is_empty(missing_profile));
  return 0;
}
