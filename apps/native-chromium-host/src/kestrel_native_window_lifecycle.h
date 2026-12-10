#ifndef KESTREL_NATIVE_WINDOW_LIFECYCLE_H_
#define KESTREL_NATIVE_WINDOW_LIFECYCLE_H_
#pragma once

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct KestrelNativeWindowLifecycle KestrelNativeWindowLifecycle;

KestrelNativeWindowLifecycle*
kestrel_native_host_window_lifecycle_create(void);
int32_t kestrel_native_host_window_lifecycle_opened(
    KestrelNativeWindowLifecycle* lifecycle);
int32_t kestrel_native_host_window_lifecycle_begin_close(
    KestrelNativeWindowLifecycle* lifecycle);
int32_t kestrel_native_host_window_lifecycle_destroyed(
    KestrelNativeWindowLifecycle* lifecycle);
void kestrel_native_host_window_lifecycle_release(
    KestrelNativeWindowLifecycle* lifecycle);

#ifdef __cplusplus
}
#endif

#endif  // KESTREL_NATIVE_WINDOW_LIFECYCLE_H_
