#ifndef KESTREL_CEF_LIFECYCLE_H_
#define KESTREL_CEF_LIFECYCLE_H_
#pragma once

#include <type_traits>

#include "include/capi/cef_app_capi.h"
#include "include/cef_app.h"

static_assert(std::is_same_v<decltype(&cef_execute_process),
                             int (*)(const cef_main_args_t*, cef_app_t*, void*)>);
static_assert(std::is_same_v<decltype(&cef_initialize),
                             int (*)(const cef_main_args_t*,
                                     const cef_settings_t*, cef_app_t*, void*)>);
static_assert(std::is_same_v<decltype(&cef_get_exit_code), int (*)(void)>);
static_assert(std::is_same_v<decltype(&cef_run_message_loop), void (*)(void)>);
static_assert(std::is_same_v<decltype(&cef_quit_message_loop), void (*)(void)>);
static_assert(std::is_same_v<decltype(&cef_shutdown), void (*)(void)>);

extern "C" {
int kestrel_cef_api_hash_matches(void);
typedef void (*kestrel_cef_pre_shutdown_cleanup_t)(void* context);
void KestrelNativeHostPreShutdownCleanup(void* context) noexcept;
#if defined(KESTREL_NATIVE_SHARED_RUST_ENTRY)
int kestrel_native_host_cef_execute_process(const cef_main_args_t* args,
                                            cef_app_t* application,
                                            void* windows_sandbox_info);
int kestrel_native_host_cef_initialize(const cef_main_args_t* args,
                                       const cef_settings_t* settings,
                                       cef_app_t* application,
                                       void* windows_sandbox_info);
int kestrel_native_host_cef_get_exit_code(void);
void kestrel_native_host_cef_run_message_loop(void);
void kestrel_native_host_cef_quit_message_loop(void);
void kestrel_native_host_cef_shutdown(void);
void kestrel_native_host_cef_run_message_loop_with_cleanup(
    kestrel_cef_pre_shutdown_cleanup_t cleanup, void* context);
#define kestrel_cef_execute_process kestrel_native_host_cef_execute_process
#define kestrel_cef_initialize kestrel_native_host_cef_initialize
#define kestrel_cef_get_exit_code kestrel_native_host_cef_get_exit_code
#define kestrel_cef_run_message_loop kestrel_native_host_cef_run_message_loop
#define kestrel_cef_quit_message_loop kestrel_native_host_cef_quit_message_loop
#define kestrel_cef_shutdown kestrel_native_host_cef_shutdown
#define kestrel_cef_run_message_loop_with_cleanup \
  kestrel_native_host_cef_run_message_loop_with_cleanup
#else
int kestrel_cef_execute_process(const cef_main_args_t* args,
                               cef_app_t* application,
                               void* windows_sandbox_info);
int kestrel_cef_initialize(const cef_main_args_t* args,
                           const cef_settings_t* settings,
                           cef_app_t* application,
                           void* windows_sandbox_info);
int kestrel_cef_get_exit_code(void);
void kestrel_cef_run_message_loop(void);
void kestrel_cef_quit_message_loop(void);
void kestrel_cef_shutdown(void);
#endif
}

#if !defined(KESTREL_NATIVE_SHARED_RUST_ENTRY)
inline void kestrel_cef_run_message_loop_with_cleanup(
    kestrel_cef_pre_shutdown_cleanup_t cleanup, void* context) {
  kestrel_cef_run_message_loop();
  cleanup(context);
  kestrel_cef_shutdown();
}
#endif

cef_app_t* KestrelCefAppToCapi(CefApp* application);

#endif  // KESTREL_CEF_LIFECYCLE_H_
