#ifndef KESTREL_NATIVE_WINDOW_LAYOUT_H_
#define KESTREL_NATIVE_WINDOW_LAYOUT_H_
#pragma once

#include <stddef.h>
#include <stdint.h>

typedef struct KestrelNativeBrowserViewport {
  double x;
  double y;
  double width;
  double height;
  int32_t visible;
} KestrelNativeBrowserViewport;

#ifdef __cplusplus
static_assert(sizeof(KestrelNativeBrowserViewport) == 40,
              "Rust browser viewport ABI size changed");
static_assert(offsetof(KestrelNativeBrowserViewport, visible) == 32,
              "Rust browser viewport ABI field offset changed");
#endif

#ifdef __cplusplus
extern "C" {
#endif

int32_t kestrel_native_host_browser_viewport_bounds(
    double container_width,
    double container_height,
    double requested_x,
    double requested_top,
    double requested_width,
    double requested_height,
    int32_t requested_visible,
    KestrelNativeBrowserViewport* output);

#ifdef __cplusplus
}
#endif

#endif  // KESTREL_NATIVE_WINDOW_LAYOUT_H_
