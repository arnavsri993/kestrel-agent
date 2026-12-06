#include "kestrel_native_browser_vault.h"

#include "kestrel_local_vault_crypto.h"

#include <CommonCrypto/CommonRandom.h>

#include <array>
#include <algorithm>
#include <cerrno>
#include <cstring>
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
constexpr size_t kMaxProfileJsonBytes = 64 * 1024;
constexpr size_t kMaxEnvelopeBytes = KESTREL_VAULT_MAX_SECRET_ENVELOPE;
constexpr std::string_view kEncryptionPurpose = "browser-autofill-vault/v1";
constexpr std::string_view kEncryptionContext =
    "com.kestrel.browser.autofill-profile.v1:";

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

bool PrivateFile(const struct stat& info) {
  return S_ISREG(info.st_mode) && info.st_uid == getuid() &&
         info.st_nlink == 1 && (info.st_mode & 0777) == 0600 &&
         info.st_size > 0 &&
         info.st_size <= static_cast<off_t>(kMaxEnvelopeBytes);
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

bool ReadEnvelopeAt(int directory, std::vector<unsigned char>* envelope,
                    bool* missing, std::string* error) {
  *missing = false;
  ScopedFd file(openat(directory, kProfileFile,
                       O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK));
  if (!file) {
    if (errno == ENOENT) { *missing = true; return true; }
    if (error) *error = "Kestrel could not read protected saved form info.";
    return false;
  }
  struct stat before {}, after {}, current {};
  if (fstat(file.get(), &before) != 0 || !PrivateFile(before)) {
    if (error) *error = "Protected saved form info has unsafe permissions.";
    return false;
  }
  envelope->assign(static_cast<size_t>(before.st_size), 0);
  const bool read = ReadAll(file.get(), envelope);
  if (!read || fstat(file.get(), &after) != 0 || !PrivateFile(after) ||
      before.st_size != after.st_size ||
      fstatat(directory, kProfileFile, &current, AT_SYMLINK_NOFOLLOW) != 0 ||
      !PrivateFile(current) || !SameFile(after, current)) {
    Clear(envelope);
    if (error) *error = "Protected saved form info changed while it was read.";
    return false;
  }
  return true;
}

bool WriteEnvelopeAt(int directory, const std::vector<unsigned char>& envelope,
                     std::string* error) {
  std::array<unsigned char, 16> random {};
  if (CCRandomGenerateBytes(random.data(), random.size()) != kCCSuccess) {
    if (error) *error = "Kestrel could not create a protected save.";
    return false;
  }
  constexpr char hex[] = "0123456789abcdef";
  std::string temporary = ".autofill-profile.pending-";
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
    if (error) *error = "Kestrel could not write protected saved form info.";
    return false;
  }
  struct stat info {};
  if (fstat(file.get(), &info) != 0 || !PrivateFile(info) ||
      info.st_size != static_cast<off_t>(envelope.size())) {
    unlinkat(directory, temporary.c_str(), 0);
    if (error) *error = "Kestrel could not verify protected saved form info.";
    return false;
  }
  struct stat existing {};
  if (fstatat(directory, kProfileFile, &existing, AT_SYMLINK_NOFOLLOW) == 0) {
    if (!PrivateFile(existing)) {
      unlinkat(directory, temporary.c_str(), 0);
      if (error) *error = "Existing saved form info has unsafe permissions.";
      return false;
    }
  } else if (errno != ENOENT) {
    unlinkat(directory, temporary.c_str(), 0);
    if (error) *error = "Kestrel could not verify existing saved form info.";
    return false;
  }
  if (renameat(directory, temporary.c_str(), directory, kProfileFile) != 0 ||
      fsync(directory) != 0) {
    unlinkat(directory, temporary.c_str(), 0);
    if (error) *error = "Kestrel could not confirm protected saved form info.";
    return false;
  }
  return true;
}

std::string EncryptionContext(const std::string& profile) {
  return std::string(kEncryptionContext) + profile;
}
}  // namespace

NativeBrowserVault::NativeBrowserVault(
    std::shared_ptr<NativeLocalVaultCrypto> crypto)
    : crypto_(std::move(crypto)) {}

NativeBrowserVault::~NativeBrowserVault() { Clear(&key_); }

bool NativeBrowserVault::Open(const std::string& profile,
                              std::string* error) {
  ready_ = false;
  Clear(&key_);
  profile_root_.clear();
  NativeLocalVault local_vault(crypto_);
  if (!local_vault.GetKey(profile, std::string(kEncryptionPurpose), false,
                          &key_, error) ||
      key_.size() != KESTREL_VAULT_KEY_SIZE) {
    Clear(&key_);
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
  if (!ready_ || key_.size() != KESTREL_VAULT_KEY_SIZE) {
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
  if (!ReadEnvelopeAt(directory.get(), &envelope, &missing_file, error))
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
      key_.data(), key_.size(), envelope.data(), envelope.size(),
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
  if (!ready_ || key_.size() != KESTREL_VAULT_KEY_SIZE) {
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
      key_.data(), key_.size(), reinterpret_cast<const uint8_t*>(json.data()),
      json.size(), envelope.data(), envelope.size(), &envelope_length);
  if (status != KESTREL_VAULT_OK || envelope_length == 0 ||
      envelope_length > envelope.size()) {
    Clear(&envelope);
    if (error) *error = "Kestrel could not encrypt saved form info.";
    return false;
  }
  envelope.resize(envelope_length);
  const bool saved = WriteEnvelopeAt(directory.get(), envelope, error);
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
