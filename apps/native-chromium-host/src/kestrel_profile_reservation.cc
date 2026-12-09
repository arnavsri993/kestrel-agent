#include "kestrel_profile_reservation.h"

#include <cstddef>
#include <memory>

extern "C" {
#if defined(KESTREL_NATIVE_SHARED_RUST_ENTRY)
void* kestrel_native_host_profile_reservation_acquire(
    const unsigned char* path,
    size_t path_length,
    int* error);
int kestrel_native_host_profile_reservation_is_current(const void* handle);
void kestrel_native_host_profile_reservation_release(void* handle);
#define kestrel_profile_reservation_acquire \
  kestrel_native_host_profile_reservation_acquire
#define kestrel_profile_reservation_is_current \
  kestrel_native_host_profile_reservation_is_current
#define kestrel_profile_reservation_release \
  kestrel_native_host_profile_reservation_release
#else
void* kestrel_profile_reservation_acquire(const unsigned char* path,
                                         size_t path_length,
                                         int* error);
int kestrel_profile_reservation_is_current(const void* handle);
void kestrel_profile_reservation_release(void* handle);
#endif
}

namespace kestrel {
ProfileReservation::ProfileReservation(void* rust_handle)
    : rust_handle_(rust_handle) {}

std::unique_ptr<ProfileReservation> ProfileReservation::Acquire(
    const std::string& canonical_profile, ProfileReservationError* error) {
  int result = 0;
  void* handle = kestrel_profile_reservation_acquire(
      reinterpret_cast<const unsigned char*>(canonical_profile.data()),
      canonical_profile.size(), &result);
  if (error) *error = static_cast<ProfileReservationError>(result);
  if (!handle) return nullptr;
  return std::unique_ptr<ProfileReservation>(new ProfileReservation(handle));
}

ProfileReservation::~ProfileReservation() {
  kestrel_profile_reservation_release(rust_handle_);
}

bool ProfileReservation::IsCurrent() const {
  return kestrel_profile_reservation_is_current(rust_handle_) == 1;
}
}  // namespace kestrel
