#ifndef KESTREL_PROFILE_RESERVATION_H_
#define KESTREL_PROFILE_RESERVATION_H_

#include <memory>
#include <string>

namespace kestrel {
enum class ProfileReservationError { kNone, kBusy, kUnsafe, kFailed };

// Reserves an external fence only. Platform ACL checks protect private data;
// the reservation does not prove that a profile is otherwise offline.
class ProfileReservation {
 public:
  static std::unique_ptr<ProfileReservation> Acquire(
      const std::string& canonical_profile, ProfileReservationError* error);
  ~ProfileReservation();
  ProfileReservation(const ProfileReservation&) = delete;
  ProfileReservation& operator=(const ProfileReservation&) = delete;
  bool IsCurrent() const;

 private:
  explicit ProfileReservation(void* rust_handle);
  void* rust_handle_;
};
}  // namespace kestrel
#endif
