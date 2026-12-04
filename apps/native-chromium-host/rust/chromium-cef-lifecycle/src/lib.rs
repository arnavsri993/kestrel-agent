#![deny(unsafe_op_in_unsafe_fn)]

use std::ffi::c_void;
use std::os::raw::c_int;

// These CEF structs cross the boundary by pointer only. Keep them opaque so
// Rust never recreates CEF-owned layouts; the C++ header checks the function
// signatures against the pinned CEF headers during the native host build.
#[repr(C)]
pub struct cef_main_args_t {
    _private: [u8; 0],
}

#[repr(C)]
pub struct cef_settings_t {
    _private: [u8; 0],
}

#[repr(C)]
pub struct cef_app_t {
    _private: [u8; 0],
}

unsafe extern "C" {
    fn kestrel_cef_api_hash_matches() -> c_int;

    #[link_name = "cef_execute_process"]
    fn cef_execute_process_ffi(
        args: *const cef_main_args_t,
        application: *mut cef_app_t,
        windows_sandbox_info: *mut c_void,
    ) -> c_int;

    #[link_name = "cef_initialize"]
    fn cef_initialize_ffi(
        args: *const cef_main_args_t,
        settings: *const cef_settings_t,
        application: *mut cef_app_t,
        windows_sandbox_info: *mut c_void,
    ) -> c_int;

    #[link_name = "cef_get_exit_code"]
    fn cef_get_exit_code_ffi() -> c_int;

    #[link_name = "cef_run_message_loop"]
    fn cef_run_message_loop_ffi();

    #[link_name = "cef_quit_message_loop"]
    fn cef_quit_message_loop_ffi();

    #[link_name = "cef_shutdown"]
    fn cef_shutdown_ffi();
}

fn require_compatible_api() {
    // The C++ adapter compares the loaded framework hash to the same
    // CEF_API_HASH_PLATFORM used by the pinned CEF wrapper archive.
    let matches = unsafe { kestrel_cef_api_hash_matches() };
    if matches != 1 {
        eprintln!("Kestrel refused to call CEF because the API hashes do not match.");
        std::process::abort();
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn kestrel_cef_execute_process(
    args: *const cef_main_args_t,
    application: *mut cef_app_t,
    windows_sandbox_info: *mut c_void,
) -> c_int {
    require_compatible_api();
    // SAFETY: the C++ caller supplies CEF-owned argument storage and an app
    // adapter created by the pinned CEF C++ wrapper for this loaded runtime.
    unsafe { cef_execute_process_ffi(args, application, windows_sandbox_info) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn kestrel_cef_initialize(
    args: *const cef_main_args_t,
    settings: *const cef_settings_t,
    application: *mut cef_app_t,
    windows_sandbox_info: *mut c_void,
) -> c_int {
    require_compatible_api();
    // SAFETY: arguments, settings, and the callback adapter remain owned by
    // the C++ host for the duration required by CEF's initialize call.
    unsafe { cef_initialize_ffi(args, settings, application, windows_sandbox_info) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn kestrel_cef_get_exit_code() -> c_int {
    // CEF explicitly permits this call after cef_initialize returns false.
    unsafe { cef_get_exit_code_ffi() }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn kestrel_cef_run_message_loop() {
    // SAFETY: the C++ host calls this only after successful initialization on
    // the same main thread used to initialize CEF.
    unsafe { cef_run_message_loop_ffi() }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn kestrel_cef_quit_message_loop() {
    // SAFETY: CEF invokes the existing callback flow on its initialized host.
    unsafe { cef_quit_message_loop_ffi() }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn kestrel_cef_shutdown() {
    // SAFETY: the C++ owner releases its CEF objects before calling shutdown.
    unsafe { cef_shutdown_ffi() }
}
