#ifndef KESTREL_NATIVE_BRIDGE_POLICY_H_
#define KESTREL_NATIVE_BRIDGE_POLICY_H_
#pragma once

#include <stddef.h>
#include <stdint.h>

extern "C" {
int kestrel_native_bridge_document_allowed(int is_main_frame,
                                           const uint8_t* document_url,
                                           size_t document_url_length,
                                           const uint8_t* trusted_shell_url,
                                           size_t trusted_shell_url_length);
int kestrel_native_bridge_channel_allowed(const uint8_t* channel,
                                          size_t length);
}

#endif  // KESTREL_NATIVE_BRIDGE_POLICY_H_
