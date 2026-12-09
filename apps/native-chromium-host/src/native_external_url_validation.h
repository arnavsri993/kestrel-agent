#ifndef KESTREL_NATIVE_EXTERNAL_URL_VALIDATION_H_
#define KESTREL_NATIVE_EXTERNAL_URL_VALIDATION_H_
#import <Foundation/Foundation.h>
#include <stddef.h>
#include <stdint.h>

extern "C" {
#if defined(KESTREL_NATIVE_SHARED_RUST_ENTRY)
int kestrel_native_host_external_url_is_allowed(const uint8_t* bytes, size_t length);
#define kestrel_native_external_url_is_allowed \
  kestrel_native_host_external_url_is_allowed
#else
int kestrel_native_external_url_is_allowed(const uint8_t* bytes, size_t length);
#endif
}

static inline bool IsAllowedKestrelExternalURL(NSURL* url) {
  if (![url isKindOfClass:NSURL.class]) return false;
  NSString* text = url.absoluteString;
  NSData* bytes = [text dataUsingEncoding:NSUTF8StringEncoding allowLossyConversion:NO];
  return bytes != nil &&
      kestrel_native_external_url_is_allowed(
          static_cast<const uint8_t*>(bytes.bytes), bytes.length) == 1;
}
#endif
