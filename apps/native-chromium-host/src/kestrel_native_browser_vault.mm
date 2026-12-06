#include "kestrel_native_browser_vault.h"

#include "kestrel_local_vault_crypto.h"

#include <CommonCrypto/CommonRandom.h>

#include <array>
#include <algorithm>
#include <cerrno>
#include <cstdint>
#include <cstring>
#include <dirent.h>
#include <fcntl.h>
#include <limits.h>
#include <string_view>
#include <sys/stat.h>
#include <unistd.h>
#include <utility>

namespace {
constexpr char kStorageDirectory[] = "secure";
constexpr char kVaultDirectory[] = "browser-vault";
constexpr char kProfileFile[] = "autofill-profile.v1";
constexpr char kPasswordDirectory[] = "passwords";
constexpr char kPasswordFileSuffix[] = ".v1";
constexpr size_t kMaxProfileJsonBytes = 64 * 1024;
constexpr size_t kMaxEnvelopeBytes = KESTREL_VAULT_MAX_SECRET_ENVELOPE;
constexpr size_t kMaxPasswordEnvelopeBytes = 16 * 1024;
constexpr size_t kMaxPasswordRecordBytes = kMaxPasswordEnvelopeBytes - 36;
constexpr size_t kMaxPasswords = 2'000;
constexpr std::string_view kEncryptionPurpose = "browser-autofill-vault/v1";
constexpr std::string_view kEncryptionContext =
    "com.kestrel.browser.autofill-profile.v1:";
constexpr std::string_view kPasswordEncryptionPurpose =
    "browser-password-vault/v1";
constexpr std::string_view kPasswordEncryptionContext =
    "com.kestrel.browser.password-entry.v1:";

void Clear(std::vector<unsigned char>* bytes) {
  if (!bytes) return;
  volatile unsigned char* data = bytes->data();
  for (size_t n = bytes->size(); n; --n) *data++ = 0;
  bytes->clear();
}

class ScopedFd {
 public:
  explicit ScopedFd(int fd = -1) : fd_(fd) {}
  ~ScopedFd() { reset(); }
  ScopedFd(const ScopedFd&) = delete;
  ScopedFd& operator=(const ScopedFd&) = delete;
  ScopedFd(ScopedFd&& other) noexcept : fd_(other.release()) {}
  ScopedFd& operator=(ScopedFd&& other) noexcept {
    if (this != &other) reset(other.release());
    return *this;
  }
  int get() const { return fd_; }
  explicit operator bool() const { return fd_ >= 0; }
  int release() { const int fd = fd_; fd_ = -1; return fd; }
  void reset(int fd = -1) {
    if (fd_ >= 0) close(fd_);
    fd_ = fd;
  }

 private:
  int fd_;
};

bool PrivateDirectory(const struct stat& info) {
  return S_ISDIR(info.st_mode) && info.st_uid == getuid() &&
         (info.st_mode & 0077) == 0;
}

bool PrivateFile(const struct stat& info,
                 size_t max_bytes = kMaxEnvelopeBytes) {
  return S_ISREG(info.st_mode) && info.st_uid == getuid() &&
         info.st_nlink == 1 && (info.st_mode & 0777) == 0600 &&
         info.st_size > 0 &&
         info.st_size <= static_cast<off_t>(max_bytes);
}

bool SameFile(const struct stat& left, const struct stat& right) {
  return left.st_dev == right.st_dev && left.st_ino == right.st_ino;
}

enum class DirectoryResult { Ready, Missing, Error };

DirectoryResult OpenPrivateChildDirectory(int parent, const char* name,
                                          bool create, ScopedFd* result,
                                          std::string* error) {
  if (create && mkdirat(parent, name, 0700) != 0 && errno != EEXIST) {
    if (error) *error = "Kestrel could not create protected browser storage.";
    return DirectoryResult::Error;
  }
  const int fd = openat(parent, name,
                        O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
  if (fd < 0) {
    if (!create && errno == ENOENT) return DirectoryResult::Missing;
    if (error) *error = "Protected browser storage is unavailable.";
    return DirectoryResult::Error;
  }
  ScopedFd opened(fd);
  struct stat info {};
  if (fstat(opened.get(), &info) != 0 || !PrivateDirectory(info)) {
    if (error) *error = "Protected browser storage has unsafe permissions.";
    return DirectoryResult::Error;
  }
  result->reset(opened.release());
  return DirectoryResult::Ready;
}

DirectoryResult OpenVaultDirectory(const std::string& profile,
                                   bool create, ScopedFd* result,
                                   std::string* error) {
  std::array<char, PATH_MAX> resolved {};
  if (profile.empty() || profile.front() != '/' ||
      !realpath(profile.c_str(), resolved.data()) || profile != resolved.data()) {
    if (error) *error = "Kestrel's protected browser profile is unavailable.";
    return DirectoryResult::Error;
  }
  ScopedFd profile_fd(open(profile.c_str(),
                           O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC));
  struct stat profile_info {};
  if (!profile_fd || fstat(profile_fd.get(), &profile_info) != 0 ||
      !PrivateDirectory(profile_info)) {
    if (error) *error = "Kestrel's protected browser profile is unavailable.";
    return DirectoryResult::Error;
  }

  ScopedFd secure_fd;
  const DirectoryResult secure = OpenPrivateChildDirectory(
      profile_fd.get(), kStorageDirectory, create, &secure_fd, error);
  if (secure != DirectoryResult::Ready) return secure;
  return OpenPrivateChildDirectory(secure_fd.get(), kVaultDirectory, create,
                                   result, error);
}

bool ReadAll(int fd, std::vector<unsigned char>* bytes) {
  size_t offset = 0;
  while (offset < bytes->size()) {
    const ssize_t count = read(fd, bytes->data() + offset,
                               bytes->size() - offset);
    if (count < 0 && errno == EINTR) continue;
    if (count <= 0) return false;
    offset += static_cast<size_t>(count);
  }
  unsigned char extra = 0;
  ssize_t count;
  do { count = read(fd, &extra, 1); } while (count < 0 && errno == EINTR);
  return count == 0;
}

bool WriteAll(int fd, const std::vector<unsigned char>& bytes) {
  size_t offset = 0;
  while (offset < bytes.size()) {
    const ssize_t count = write(fd, bytes.data() + offset,
                                bytes.size() - offset);
    if (count < 0 && errno == EINTR) continue;
    if (count <= 0) return false;
    offset += static_cast<size_t>(count);
  }
  return true;
}

bool ReadEnvelopeAt(int directory, const std::string& filename,
                    std::vector<unsigned char>* envelope, bool* missing,
                    std::string* error,
                    size_t max_bytes = kMaxEnvelopeBytes) {
  *missing = false;
  ScopedFd file(openat(directory, filename.c_str(),
                       O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK));
  if (!file) {
    if (errno == ENOENT) { *missing = true; return true; }
    if (error) *error = "Kestrel could not read protected browser data.";
    return false;
  }
  struct stat before {}, after {}, current {};
  if (fstat(file.get(), &before) != 0 || !PrivateFile(before, max_bytes)) {
    if (error) *error = "Protected browser data has unsafe permissions.";
    return false;
  }
  envelope->assign(static_cast<size_t>(before.st_size), 0);
  const bool read = ReadAll(file.get(), envelope);
  if (!read || fstat(file.get(), &after) != 0 ||
      !PrivateFile(after, max_bytes) ||
      before.st_size != after.st_size ||
      fstatat(directory, filename.c_str(), &current, AT_SYMLINK_NOFOLLOW) != 0 ||
      !PrivateFile(current, max_bytes) || !SameFile(after, current)) {
    Clear(envelope);
    if (error) *error = "Protected browser data changed while it was read.";
    return false;
  }
  return true;
}

bool WriteEnvelopeAt(int directory, const std::string& filename,
                     const std::string& temporary_prefix,
                     const std::vector<unsigned char>& envelope,
                     std::string* error,
                     size_t max_bytes = kMaxEnvelopeBytes) {
  if (filename.empty() || filename.find('/') != std::string::npos ||
      temporary_prefix.empty() ||
      envelope.size() > max_bytes) {
    if (error) *error = "Protected browser storage record is invalid.";
    return false;
  }
  std::array<unsigned char, 16> random {};
  if (CCRandomGenerateBytes(random.data(), random.size()) != kCCSuccess) {
    if (error) *error = "Kestrel could not create a protected save.";
    return false;
  }
  constexpr char hex[] = "0123456789abcdef";
  std::string temporary = temporary_prefix;
  for (unsigned char byte : random) {
    temporary.push_back(hex[byte >> 4]);
    temporary.push_back(hex[byte & 15]);
  }
  ScopedFd file(openat(directory, temporary.c_str(),
                       O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC,
                       0600));
  if (!file || fchmod(file.get(), 0600) != 0 ||
      !WriteAll(file.get(), envelope) || fsync(file.get()) != 0) {
    unlinkat(directory, temporary.c_str(), 0);
    if (error) *error = "Kestrel could not write protected browser data.";
    return false;
  }
  struct stat info {};
  if (fstat(file.get(), &info) != 0 || !PrivateFile(info, max_bytes) ||
      info.st_size != static_cast<off_t>(envelope.size())) {
    unlinkat(directory, temporary.c_str(), 0);
    if (error) *error = "Kestrel could not verify protected browser data.";
    return false;
  }
  struct stat existing {};
  if (fstatat(directory, filename.c_str(), &existing, AT_SYMLINK_NOFOLLOW) == 0) {
    if (!PrivateFile(existing, max_bytes)) {
      unlinkat(directory, temporary.c_str(), 0);
      if (error) *error = "Existing protected browser data has unsafe permissions.";
      return false;
    }
  } else if (errno != ENOENT) {
    unlinkat(directory, temporary.c_str(), 0);
    if (error) *error = "Kestrel could not verify existing protected browser data.";
    return false;
  }
  if (renameat(directory, temporary.c_str(), directory, filename.c_str()) != 0 ||
      fsync(directory) != 0) {
    unlinkat(directory, temporary.c_str(), 0);
    if (error) *error = "Kestrel could not confirm protected browser data.";
    return false;
  }
  return true;
}

std::string EncryptionContext(const std::string& profile) {
  return std::string(kEncryptionContext) + profile;
}

std::string PasswordEncryptionContext(const std::string& profile,
                                      const std::string& id) {
  return std::string(kPasswordEncryptionContext) + profile + ":" + id;
}

DirectoryResult OpenPasswordDirectory(const std::string& profile, bool create,
                                     ScopedFd* result,
                                     std::string* error) {
  ScopedFd vault_directory;
  const DirectoryResult vault =
      OpenVaultDirectory(profile, create, &vault_directory, error);
  if (vault != DirectoryResult::Ready) return vault;
  return OpenPrivateChildDirectory(vault_directory.get(), kPasswordDirectory,
                                   create, result, error);
}

bool ValidPasswordId(const std::string& id) {
  constexpr std::string_view prefix = "password-";
  if (!id.starts_with(prefix) || id.size() != prefix.size() + 36) return false;
  for (size_t index = prefix.size(); index < id.size(); ++index) {
    const size_t uuid_index = index - prefix.size();
    if (uuid_index == 8 || uuid_index == 13 || uuid_index == 18 ||
        uuid_index == 23) {
      if (id[index] != '-') return false;
    } else if (!((id[index] >= '0' && id[index] <= '9') ||
                 (id[index] >= 'a' && id[index] <= 'f'))) {
      return false;
    }
  }
  return true;
}

bool ValidPasswordRecord(const NativeBrowserPassword& password) {
  return ValidPasswordId(password.id) &&
         password.origin.rfind("https://", 0) == 0 &&
         password.origin.size() > 8 &&
         password.origin.find_first_of("/?#", 8) == std::string::npos &&
         password.origin.find('@', 8) == std::string::npos &&
         password.origin.find('\0') == std::string::npos &&
         !password.title.empty() && password.title.size() <= 200 &&
         password.title.find('\0') == std::string::npos &&
         password.username.size() <= 500 &&
         password.username.find('\0') == std::string::npos &&
         !password.password.empty() && password.password.size() <= 4'096 &&
         password.password.find('\0') == std::string::npos &&
         !password.created_at.empty() && password.created_at.size() <= 64 &&
         password.created_at.find('\0') == std::string::npos &&
         !password.updated_at.empty() && password.updated_at.size() <= 64 &&
         password.updated_at.find('\0') == std::string::npos &&
         password.last_used_at.size() <= 64 &&
         password.last_used_at.find('\0') == std::string::npos;
}

bool AppendPasswordField(const std::string& value,
                         std::vector<unsigned char>* record) {
  if (value.size() > UINT32_MAX ||
      record->size() > kMaxPasswordRecordBytes - 4 ||
      value.size() > kMaxPasswordRecordBytes - record->size() - 4) {
    return false;
  }
  const uint32_t length = static_cast<uint32_t>(value.size());
  record->push_back(static_cast<unsigned char>((length >> 24) & 0xff));
  record->push_back(static_cast<unsigned char>((length >> 16) & 0xff));
  record->push_back(static_cast<unsigned char>((length >> 8) & 0xff));
  record->push_back(static_cast<unsigned char>(length & 0xff));
  record->insert(record->end(), value.begin(), value.end());
  return true;
}

bool SerializePassword(const NativeBrowserPassword& password,
                       std::vector<unsigned char>* record) {
  if (!record || !ValidPasswordRecord(password)) return false;
  record->assign({'K', 'P', 'W', '1'});
  const bool serialized =
      AppendPasswordField(password.id, record) &&
      AppendPasswordField(password.origin, record) &&
      AppendPasswordField(password.title, record) &&
      AppendPasswordField(password.username, record) &&
      AppendPasswordField(password.password, record) &&
      AppendPasswordField(password.created_at, record) &&
      AppendPasswordField(password.updated_at, record) &&
      AppendPasswordField(password.last_used_at, record);
  if (!serialized) Clear(record);
  return serialized;
}

bool ReadPasswordField(const std::vector<unsigned char>& record,
                       size_t* offset, std::string* value) {
  if (!offset || !value || *offset > record.size() ||
      record.size() - *offset < 4) return false;
  const uint32_t length =
      (static_cast<uint32_t>(record[*offset]) << 24) |
      (static_cast<uint32_t>(record[*offset + 1]) << 16) |
      (static_cast<uint32_t>(record[*offset + 2]) << 8) |
      static_cast<uint32_t>(record[*offset + 3]);
  *offset += 4;
  if (length > record.size() - *offset) return false;
  value->assign(reinterpret_cast<const char*>(record.data() + *offset), length);
  *offset += length;
  return value->find('\0') == std::string::npos;
}

void ClearPassword(NativeBrowserPassword* password) {
  if (!password) return;
  volatile char* bytes = password->password.data();
  for (size_t count = password->password.size(); count; --count) *bytes++ = 0;
  password->password.clear();
}

void ClearPasswords(std::vector<NativeBrowserPassword>* passwords) {
  if (!passwords) return;
  for (NativeBrowserPassword& password : *passwords) ClearPassword(&password);
  passwords->clear();
}

bool DeserializePassword(const std::vector<unsigned char>& record,
                         const std::string& expected_id,
                         NativeBrowserPassword* password) {
  if (!password || record.size() < 4 || record.size() > kMaxPasswordRecordBytes ||
      !std::equal(record.begin(), record.begin() + 4,
                  std::array<unsigned char, 4>{'K', 'P', 'W', '1'}.begin())) {
    return false;
  }
  NativeBrowserPassword decoded;
  size_t offset = 4;
  if (!ReadPasswordField(record, &offset, &decoded.id) ||
      !ReadPasswordField(record, &offset, &decoded.origin) ||
      !ReadPasswordField(record, &offset, &decoded.title) ||
      !ReadPasswordField(record, &offset, &decoded.username) ||
      !ReadPasswordField(record, &offset, &decoded.password) ||
      !ReadPasswordField(record, &offset, &decoded.created_at) ||
      !ReadPasswordField(record, &offset, &decoded.updated_at) ||
      !ReadPasswordField(record, &offset, &decoded.last_used_at) ||
      offset != record.size() || decoded.id != expected_id ||
      !ValidPasswordRecord(decoded)) {
    ClearPassword(&decoded);
    return false;
  }
  *password = std::move(decoded);
  return true;
}

std::string PasswordFilename(const std::string& id) {
  return id + kPasswordFileSuffix;
}
}  // namespace

NativeBrowserVault::NativeBrowserVault(
    std::shared_ptr<NativeLocalVaultCrypto> crypto)
    : crypto_(std::move(crypto)) {}

NativeBrowserVault::~NativeBrowserVault() {
  Clear(&autofill_key_);
  Clear(&password_key_);
}

bool NativeBrowserVault::Open(const std::string& profile,
                              std::string* error) {
  ready_ = false;
  Clear(&autofill_key_);
  Clear(&password_key_);
  profile_root_.clear();
  NativeLocalVault local_vault(crypto_);
  if (!local_vault.GetKey(profile, std::string(kEncryptionPurpose), false,
                          &autofill_key_, error) ||
      autofill_key_.size() != KESTREL_VAULT_KEY_SIZE ||
      !local_vault.GetKey(profile, std::string(kPasswordEncryptionPurpose),
                          false, &password_key_, error) ||
      password_key_.size() != KESTREL_VAULT_KEY_SIZE) {
    Clear(&autofill_key_);
    Clear(&password_key_);
    if (error && error->empty())
      *error = "Kestrel's protected browser vault is unavailable.";
    return false;
  }
  profile_root_ = profile;
  ready_ = true;
  if (error) error->clear();
  return true;
}

bool NativeBrowserVault::ReadAutofillProfile(std::string* json,
                                             std::string* error) const {
  if (!json) {
    if (error) *error = "Saved form info output is unavailable.";
    return false;
  }
  json->clear();
  if (!ready_ || autofill_key_.size() != KESTREL_VAULT_KEY_SIZE) {
    if (error) *error = "Kestrel's protected browser vault is unavailable.";
    return false;
  }
  ScopedFd directory;
  const DirectoryResult opened = OpenVaultDirectory(
      profile_root_, false, &directory, error);
  if (opened == DirectoryResult::Error) return false;
  if (opened == DirectoryResult::Missing) {
    *json = "{}";
    if (error) error->clear();
    return true;
  }
  std::vector<unsigned char> envelope;
  bool missing_file = false;
  if (!ReadEnvelopeAt(directory.get(), kProfileFile, &envelope,
                      &missing_file, error))
    return false;
  if (missing_file) {
    *json = "{}";
    if (error) error->clear();
    return true;
  }
  std::vector<unsigned char> plaintext(KESTREL_VAULT_MAX_SECRET, 0);
  size_t plaintext_length = 0;
  const std::string context = EncryptionContext(profile_root_);
  const int32_t status = kestrel_vault_decrypt(
      reinterpret_cast<const uint8_t*>(context.data()), context.size(),
      autofill_key_.data(), autofill_key_.size(), envelope.data(), envelope.size(),
      plaintext.data(), plaintext.size(), &plaintext_length);
  Clear(&envelope);
  if (status != KESTREL_VAULT_OK || plaintext_length > kMaxProfileJsonBytes ||
      std::find(plaintext.begin(), plaintext.begin() + plaintext_length, 0) !=
          plaintext.begin() + plaintext_length) {
    Clear(&plaintext);
    if (error) *error = "Kestrel could not authenticate protected saved form info.";
    return false;
  }
  json->assign(reinterpret_cast<const char*>(plaintext.data()), plaintext_length);
  Clear(&plaintext);
  if (error) error->clear();
  return true;
}

bool NativeBrowserVault::SaveAutofillProfile(const std::string& json,
                                             std::string* error) {
  if (!ready_ || autofill_key_.size() != KESTREL_VAULT_KEY_SIZE) {
    if (error) *error = "Kestrel's protected browser vault is unavailable.";
    return false;
  }
  if (json.empty() || json.size() > kMaxProfileJsonBytes ||
      json.find('\0') != std::string::npos) {
    if (error) *error = "Saved form info is invalid or too large.";
    return false;
  }
  std::string previous;
  if (!ReadAutofillProfile(&previous, error)) return false;
  volatile char* previous_bytes = previous.data();
  for (size_t n = previous.size(); n; --n) *previous_bytes++ = 0;

  ScopedFd directory;
  if (OpenVaultDirectory(profile_root_, true, &directory, error) !=
      DirectoryResult::Ready) return false;
  std::vector<unsigned char> envelope(kMaxEnvelopeBytes, 0);
  size_t envelope_length = 0;
  const std::string context = EncryptionContext(profile_root_);
  const int32_t status = kestrel_vault_encrypt(
      reinterpret_cast<const uint8_t*>(context.data()), context.size(),
      autofill_key_.data(), autofill_key_.size(), reinterpret_cast<const uint8_t*>(json.data()),
      json.size(), envelope.data(), envelope.size(), &envelope_length);
  if (status != KESTREL_VAULT_OK || envelope_length == 0 ||
      envelope_length > envelope.size()) {
    Clear(&envelope);
    if (error) *error = "Kestrel could not encrypt saved form info.";
    return false;
  }
  envelope.resize(envelope_length);
  const bool saved = WriteEnvelopeAt(directory.get(), kProfileFile,
                                     ".autofill-profile.pending-", envelope,
                                     error);
  Clear(&envelope);
  if (saved && error) error->clear();
  return saved;
}

bool NativeBrowserVault::RemoveAutofillProfile(std::string* error) {
  if (!ready_) {
    if (error) *error = "Kestrel's protected browser vault is unavailable.";
    return false;
  }
  std::string previous;
  if (!ReadAutofillProfile(&previous, error)) return false;
  volatile char* previous_bytes = previous.data();
  for (size_t n = previous.size(); n; --n) *previous_bytes++ = 0;
  ScopedFd directory;
  const DirectoryResult opened = OpenVaultDirectory(
      profile_root_, false, &directory, error);
  if (opened == DirectoryResult::Missing) {
    if (error) error->clear();
    return true;
  }
  if (opened != DirectoryResult::Ready) return false;
  struct stat info {};
  if (fstatat(directory.get(), kProfileFile, &info, AT_SYMLINK_NOFOLLOW) != 0) {
    if (errno == ENOENT) { if (error) error->clear(); return true; }
    if (error) *error = "Kestrel could not inspect protected saved form info.";
    return false;
  }
  if (!PrivateFile(info)) {
    if (error) *error = "Protected saved form info has unsafe permissions.";
    return false;
  }
  if (unlinkat(directory.get(), kProfileFile, 0) != 0 ||
      fsync(directory.get()) != 0) {
    if (error) *error = "Kestrel could not confirm removal of saved form info.";
    return false;
  }
  if (error) error->clear();
  return true;
}

bool NativeBrowserVault::ReadPasswords(
    std::vector<NativeBrowserPassword>* passwords, std::string* error) const {
  if (!passwords) {
    if (error) *error = "Saved passwords output is unavailable.";
    return false;
  }
  ClearPasswords(passwords);
  if (!ready_ || password_key_.size() != KESTREL_VAULT_KEY_SIZE) {
    if (error) *error = "Kestrel's protected browser vault is unavailable.";
    return false;
  }
  ScopedFd directory;
  const DirectoryResult opened = OpenPasswordDirectory(
      profile_root_, false, &directory, error);
  if (opened == DirectoryResult::Missing) {
    if (error) error->clear();
    return true;
  }
  if (opened != DirectoryResult::Ready) return false;
  ScopedFd listing_fd(dup(directory.get()));
  if (!listing_fd) {
    if (error) *error = "Kestrel could not inspect protected saved passwords.";
    return false;
  }
  DIR* raw_listing = fdopendir(listing_fd.release());
  if (!raw_listing) {
    if (error) *error = "Kestrel could not inspect protected saved passwords.";
    return false;
  }
  std::unique_ptr<DIR, int (*)(DIR*)> listing(raw_listing, closedir);
  errno = 0;
  while (dirent* item = readdir(listing.get())) {
    const std::string filename(item->d_name);
    if (filename.rfind(".password.pending-", 0) == 0) continue;
    if (!filename.starts_with("password-") ||
        !filename.ends_with(kPasswordFileSuffix)) {
      continue;
    }
    const std::string id = filename.substr(
        0, filename.size() - std::char_traits<char>::length(kPasswordFileSuffix));
    if (!ValidPasswordId(id) || passwords->size() >= kMaxPasswords) {
      ClearPasswords(passwords);
      if (error) *error = "Protected saved passwords contain an invalid record.";
      return false;
    }
    std::vector<unsigned char> envelope;
    bool missing = false;
    if (!ReadEnvelopeAt(directory.get(), filename, &envelope, &missing, error,
                        kMaxPasswordEnvelopeBytes) || missing) {
      Clear(&envelope);
      ClearPasswords(passwords);
      if (error && error->empty())
        *error = "Protected saved passwords changed while they were read.";
      return false;
    }
    std::vector<unsigned char> plaintext(kMaxPasswordRecordBytes, 0);
    size_t plaintext_length = 0;
    const std::string context = PasswordEncryptionContext(profile_root_, id);
    const int32_t status = kestrel_vault_decrypt(
        reinterpret_cast<const uint8_t*>(context.data()), context.size(),
        password_key_.data(), password_key_.size(), envelope.data(),
        envelope.size(), plaintext.data(), plaintext.size(), &plaintext_length);
    Clear(&envelope);
    std::vector<unsigned char> record;
    if (status == KESTREL_VAULT_OK && plaintext_length > 0 &&
        plaintext_length <= plaintext.size()) {
      record.assign(plaintext.begin(), plaintext.begin() + plaintext_length);
    }
    Clear(&plaintext);
    NativeBrowserPassword password;
    const bool decoded = !record.empty() &&
        DeserializePassword(record, id, &password);
    Clear(&record);
    if (!decoded) {
      ClearPassword(&password);
      ClearPasswords(passwords);
      if (error) *error = "Kestrel could not authenticate protected saved passwords.";
      return false;
    }
    passwords->push_back(std::move(password));
    errno = 0;
  }
  if (errno != 0) {
    ClearPasswords(passwords);
    if (error) *error = "Kestrel could not inspect protected saved passwords.";
    return false;
  }
  std::stable_sort(passwords->begin(), passwords->end(),
                   [](const NativeBrowserPassword& left,
                      const NativeBrowserPassword& right) {
    const std::string& left_at = left.last_used_at.empty()
                                     ? left.updated_at : left.last_used_at;
    const std::string& right_at = right.last_used_at.empty()
                                      ? right.updated_at : right.last_used_at;
    return left_at > right_at;
  });
  if (error) error->clear();
  return true;
}

bool NativeBrowserVault::SavePassword(const NativeBrowserPassword& password,
                                      std::string* error) {
  if (!ready_ || password_key_.size() != KESTREL_VAULT_KEY_SIZE) {
    if (error) *error = "Kestrel's protected browser vault is unavailable.";
    return false;
  }
  std::vector<unsigned char> record;
  if (!SerializePassword(password, &record)) {
    if (error) *error = "Saved password is invalid or too large.";
    return false;
  }
  std::vector<NativeBrowserPassword> existing;
  if (!ReadPasswords(&existing, error)) {
    Clear(&record);
    return false;
  }
  const bool already_exists = std::any_of(
      existing.begin(), existing.end(), [&](const NativeBrowserPassword& item) {
        return item.id == password.id;
      });
  const bool can_add = already_exists || existing.size() < kMaxPasswords;
  ClearPasswords(&existing);
  if (!can_add) {
    Clear(&record);
    if (error) *error = "Kestrel can store up to 2,000 saved passwords.";
    return false;
  }
  ScopedFd directory;
  if (OpenPasswordDirectory(profile_root_, true, &directory, error) !=
      DirectoryResult::Ready) {
    Clear(&record);
    return false;
  }
  std::vector<unsigned char> envelope(kMaxPasswordEnvelopeBytes, 0);
  size_t envelope_length = 0;
  const std::string context =
      PasswordEncryptionContext(profile_root_, password.id);
  const int32_t status = kestrel_vault_encrypt(
      reinterpret_cast<const uint8_t*>(context.data()), context.size(),
      password_key_.data(), password_key_.size(), record.data(), record.size(),
      envelope.data(), envelope.size(), &envelope_length);
  Clear(&record);
  if (status != KESTREL_VAULT_OK || envelope_length == 0 ||
      envelope_length > envelope.size()) {
    Clear(&envelope);
    if (error) *error = "Kestrel could not encrypt the saved password.";
    return false;
  }
  envelope.resize(envelope_length);
  const bool saved = WriteEnvelopeAt(
      directory.get(), PasswordFilename(password.id),
      ".password.pending-", envelope, error, kMaxPasswordEnvelopeBytes);
  Clear(&envelope);
  if (saved && error) error->clear();
  return saved;
}

bool NativeBrowserVault::RemovePassword(const std::string& id,
                                        std::string* error) {
  if (!ready_ || password_key_.size() != KESTREL_VAULT_KEY_SIZE) {
    if (error) *error = "Kestrel's protected browser vault is unavailable.";
    return false;
  }
  if (!ValidPasswordId(id)) {
    if (error) *error = "Saved password ID is invalid.";
    return false;
  }
  ScopedFd directory;
  const DirectoryResult opened = OpenPasswordDirectory(
      profile_root_, false, &directory, error);
  if (opened == DirectoryResult::Missing) {
    if (error) error->clear();
    return true;
  }
  if (opened != DirectoryResult::Ready) return false;
  const std::string filename = PasswordFilename(id);
  std::vector<unsigned char> envelope;
  bool missing = false;
  if (!ReadEnvelopeAt(directory.get(), filename, &envelope, &missing, error,
                      kMaxPasswordEnvelopeBytes)) {
    Clear(&envelope);
    return false;
  }
  if (missing) {
    if (error) error->clear();
    return true;
  }
  std::vector<unsigned char> plaintext(kMaxPasswordRecordBytes, 0);
  size_t plaintext_length = 0;
  const std::string context = PasswordEncryptionContext(profile_root_, id);
  const int32_t status = kestrel_vault_decrypt(
      reinterpret_cast<const uint8_t*>(context.data()), context.size(),
      password_key_.data(), password_key_.size(), envelope.data(),
      envelope.size(), plaintext.data(), plaintext.size(), &plaintext_length);
  Clear(&envelope);
  std::vector<unsigned char> record;
  if (status == KESTREL_VAULT_OK && plaintext_length > 0 &&
      plaintext_length <= plaintext.size()) {
    record.assign(plaintext.begin(), plaintext.begin() + plaintext_length);
  }
  Clear(&plaintext);
  NativeBrowserPassword password;
  const bool decoded = !record.empty() && DeserializePassword(record, id, &password);
  Clear(&record);
  ClearPassword(&password);
  if (!decoded) {
    if (error) *error = "Kestrel could not authenticate the saved password.";
    return false;
  }
  struct stat info {};
  if (fstatat(directory.get(), filename.c_str(), &info,
              AT_SYMLINK_NOFOLLOW) != 0 ||
      !PrivateFile(info, kMaxPasswordEnvelopeBytes)) {
    if (error) *error = "Protected saved password has unsafe permissions.";
    return false;
  }
  if (unlinkat(directory.get(), filename.c_str(), 0) != 0 ||
      fsync(directory.get()) != 0) {
    if (error) *error = "Kestrel could not confirm removal of the saved password.";
    return false;
  }
  if (error) error->clear();
  return true;
}
