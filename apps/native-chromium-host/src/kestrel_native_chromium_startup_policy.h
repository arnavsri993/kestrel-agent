#ifndef KESTREL_NATIVE_CHROMIUM_STARTUP_POLICY_H_
#define KESTREL_NATIVE_CHROMIUM_STARTUP_POLICY_H_
#pragma once

#include <cstdint>

enum KestrelNativeChromiumStartupPolicy : uint32_t {
  kAppendDisableFieldTrialConfig = 1u << 0,
  kAppendLiveExtensionsSwitch = 1u << 1,
  kAppendDisableBackgroundNetworking = 1u << 2,
  kAppendDisableComponentUpdate = 1u << 3,
  kAppendDisableComponentExtensionsWithBackgroundPages = 1u << 4,
  kAppendDisableExtensions = 1u << 5,
  kAppendRemoteDebuggingPipe = 1u << 6,
  kLoadPersistedUserExtensions = 1u << 7,
  kAppendDisableDefaultApps = 1u << 8,
  kAppendDisableDomainReliability = 1u << 9,
  kAppendDisableSync = 1u << 10,
  kAppendMetricsRecordingOnly = 1u << 11,
  kAppendNoDefaultBrowserCheck = 1u << 12,
  kAppendNoFirstRun = 1u << 13,
};

extern "C" {
#if defined(KESTREL_NATIVE_SHARED_RUST_ENTRY)
uint32_t kestrel_native_host_chromium_startup_policy(
#else
uint32_t kestrel_native_chromium_startup_policy(
#endif
    int browser_process,
    int extension_workbench,
    int user_extensions_enabled,
    int live_extensions_enabled,
    int live_extensions_switch_present,
    int desktop_ui_path_present);

#if defined(KESTREL_NATIVE_SHARED_RUST_ENTRY)
#define kestrel_native_chromium_startup_policy \
  kestrel_native_host_chromium_startup_policy
#endif
}

#endif  // KESTREL_NATIVE_CHROMIUM_STARTUP_POLICY_H_
