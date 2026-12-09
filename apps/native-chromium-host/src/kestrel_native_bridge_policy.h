#ifndef KESTREL_NATIVE_BRIDGE_POLICY_H_
#define KESTREL_NATIVE_BRIDGE_POLICY_H_
#pragma once

#include <stddef.h>
#include <stdint.h>

extern "C" {
#if defined(KESTREL_NATIVE_SHARED_RUST_ENTRY)
int kestrel_native_host_bridge_document_allowed(
    int is_main_frame,
    const uint8_t* document_url,
    size_t document_url_length,
    const uint8_t* trusted_shell_url,
    size_t trusted_shell_url_length);
int kestrel_native_host_bridge_channel_allowed(const uint8_t* channel,
                                                size_t length);
#define kestrel_native_bridge_document_allowed \
  kestrel_native_host_bridge_document_allowed
#define kestrel_native_bridge_channel_allowed \
  kestrel_native_host_bridge_channel_allowed
#else
int kestrel_native_bridge_document_allowed(int is_main_frame,
                                           const uint8_t* document_url,
                                           size_t document_url_length,
                                           const uint8_t* trusted_shell_url,
                                           size_t trusted_shell_url_length);
int kestrel_native_bridge_channel_allowed(const uint8_t* channel,
                                          size_t length);
#endif
}

#endif  // KESTREL_NATIVE_BRIDGE_POLICY_H_
