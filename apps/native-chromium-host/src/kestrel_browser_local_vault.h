#pragma once
#include "kestrel_local_vault.h"
#include <string>

// Main-browser-only. Must succeed before CefInitialize or a Core broker starts.
// A stock CEF framework cannot silently fall back to Keychain or a mock key.
bool ConfigureNativeBrowserLocalVault(const std::string& canonical_profile,
                                     bool disposable_test,
                                     std::string* error);

#if defined(KESTREL_NATIVE_BROWSER_LOCAL_VAULT_TESTING)
// Test-only injection keeps the disposable-profile fixture independent of a
// hardware key while exercising the real profile and no-overwrite checks.
bool ConfigureNativeBrowserLocalVaultForTesting(
    const std::string& canonical_profile, bool disposable_test,
    std::shared_ptr<NativeLocalVaultCrypto> crypto, std::string* error);
#endif
