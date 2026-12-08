#![deny(unsafe_op_in_unsafe_fn)]

use std::ffi::CStr;
use std::os::raw::{c_char, c_int};
use std::ptr;

pub const APPEND_DISABLE_FIELD_TRIAL_CONFIG: u32 = 1 << 0;
pub const APPEND_LIVE_EXTENSIONS_SWITCH: u32 = 1 << 1;
pub const APPEND_DISABLE_BACKGROUND_NETWORKING: u32 = 1 << 2;
pub const APPEND_DISABLE_COMPONENT_UPDATE: u32 = 1 << 3;
pub const APPEND_DISABLE_COMPONENT_EXTENSIONS_WITH_BACKGROUND_PAGES: u32 = 1 << 4;
pub const APPEND_DISABLE_EXTENSIONS: u32 = 1 << 5;
pub const APPEND_REMOTE_DEBUGGING_PIPE: u32 = 1 << 6;
pub const LOAD_PERSISTED_USER_EXTENSIONS: u32 = 1 << 7;
pub const APPEND_DISABLE_DEFAULT_APPS: u32 = 1 << 8;
pub const APPEND_DISABLE_DOMAIN_RELIABILITY: u32 = 1 << 9;
pub const APPEND_DISABLE_SYNC: u32 = 1 << 10;
pub const APPEND_METRICS_RECORDING_ONLY: u32 = 1 << 11;
pub const APPEND_NO_DEFAULT_BROWSER_CHECK: u32 = 1 << 12;
pub const APPEND_NO_FIRST_RUN: u32 = 1 << 13;

const BROWSER_PROCESS_DEFAULTS: u32 = APPEND_DISABLE_FIELD_TRIAL_CONFIG
    | APPEND_DISABLE_DEFAULT_APPS
    | APPEND_DISABLE_DOMAIN_RELIABILITY
    | APPEND_DISABLE_SYNC
    | APPEND_METRICS_RECORDING_ONLY
    | APPEND_NO_DEFAULT_BROWSER_CHECK
    | APPEND_NO_FIRST_RUN;

fn is_sandbox_override(argument: &[u8]) -> bool {
    let switch = argument
        .split(|byte| *byte == b'=')
        .next()
        .unwrap_or(argument);
    switch == b"--kestrel-allow-no-sandbox" || switch == b"--no-sandbox"
}

fn sandbox_override_allowed(release_build: c_int) -> bool {
    release_build == 0
}

/// Tell the native CEF adapter whether the diagnostic sandbox override may be
/// honored. Unknown build modes fail closed.
#[no_mangle]
pub extern "C" fn kestrel_native_sandbox_override_allowed(release_build: c_int) -> c_int {
    c_int::from(sandbox_override_allowed(release_build))
}

/// Read the native process argument vector and check for a sandbox override.
/// Release builds always reject these flags, including `--flag=value` forms.
///
/// # Safety
/// `argv` must point to `argc` readable, null-terminated C strings.
#[no_mangle]
pub unsafe extern "C" fn kestrel_native_sandbox_override_requested(
    release_build: c_int,
    argc: c_int,
    argv: *mut *mut c_char,
) -> c_int {
    if !sandbox_override_allowed(release_build) || argc <= 1 || argv.is_null() {
        return 0;
    }

    for index in 1..argc as usize {
        let argument = unsafe { *argv.add(index) };
        if argument.is_null() {
            continue;
        }
        if is_sandbox_override(unsafe { CStr::from_ptr(argument) }.to_bytes()) {
            return 1;
        }
    }
    0
}

/// Remove sandbox override arguments from a release process before CEF parses
/// them. Development builds retain the arguments for local diagnosis.
///
/// # Safety
/// `argc` must point to a valid argument count, and `argv` must point to the
/// writable `argc + 1` entries of a standard null-terminated process argv.
#[no_mangle]
pub unsafe extern "C" fn kestrel_native_filter_sandbox_arguments(
    release_build: c_int,
    argc: *mut c_int,
    argv: *mut *mut c_char,
) -> c_int {
    if sandbox_override_allowed(release_build) || argc.is_null() || argv.is_null() {
        return 0;
    }

    let argument_count = unsafe { *argc };
    if argument_count <= 1 {
        return 0;
    }

    let mut output = 1usize;
    for input in 1..argument_count as usize {
        let argument = unsafe { *argv.add(input) };
        let remove = !argument.is_null()
            && is_sandbox_override(unsafe { CStr::from_ptr(argument) }.to_bytes());
        if !remove {
            unsafe { *argv.add(output) = argument };
            output += 1;
        }
    }

    let removed = argument_count as usize - output;
    unsafe {
        *argv.add(output) = ptr::null_mut();
        *argc = output as c_int;
    }
    removed as c_int
}

/// Return the startup actions the native CEF host should apply.
///
/// The CEF host remains responsible for calling CEF's command-line API. This
/// function keeps the cross-platform policy decisions in Rust so they can be
/// tested on every supported host platform.
#[no_mangle]
pub extern "C" fn kestrel_native_chromium_startup_policy(
    browser_process: i32,
    extension_workbench: i32,
    user_extensions_enabled: i32,
    live_extensions_enabled: i32,
    live_extensions_switch_present: i32,
    desktop_ui_path_present: i32,
) -> u32 {
    if browser_process == 0 {
        return 0;
    }

    let mut policy = BROWSER_PROCESS_DEFAULTS;

    if live_extensions_enabled != 0 {
        policy |= APPEND_LIVE_EXTENSIONS_SWITCH;
    }

    if desktop_ui_path_present == 0 {
        policy |= APPEND_DISABLE_BACKGROUND_NETWORKING
            | APPEND_DISABLE_COMPONENT_UPDATE
            | APPEND_DISABLE_COMPONENT_EXTENSIONS_WITH_BACKGROUND_PAGES;
    }

    if extension_workbench == 0 && user_extensions_enabled == 0 {
        policy |= APPEND_DISABLE_EXTENSIONS;
    }

    if user_extensions_enabled != 0 {
        if live_extensions_enabled != 0 || live_extensions_switch_present != 0 {
            policy |= APPEND_REMOTE_DEBUGGING_PIPE;
        } else {
            policy |= LOAD_PERSISTED_USER_EXTENSIONS;
        }
    }

    policy
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn browser_process_defaults_disable_unrequested_features_and_network_activity() {
        assert_eq!(
            kestrel_native_chromium_startup_policy(1, 0, 0, 0, 0, 0),
            BROWSER_PROCESS_DEFAULTS
                | APPEND_DISABLE_BACKGROUND_NETWORKING
                | APPEND_DISABLE_COMPONENT_UPDATE
                | APPEND_DISABLE_COMPONENT_EXTENSIONS_WITH_BACKGROUND_PAGES
                | APPEND_DISABLE_EXTENSIONS
        );
    }

    #[test]
    fn workbench_and_user_extensions_keep_extension_loading_enabled() {
        let workbench = kestrel_native_chromium_startup_policy(1, 1, 0, 0, 0, 0);
        assert_eq!(workbench & APPEND_DISABLE_EXTENSIONS, 0);

        let user_extensions = kestrel_native_chromium_startup_policy(1, 0, 1, 0, 0, 0);
        assert_eq!(user_extensions & APPEND_DISABLE_EXTENSIONS, 0);
        assert_ne!(user_extensions & LOAD_PERSISTED_USER_EXTENSIONS, 0);
    }

    #[test]
    fn live_extensions_use_the_pipe_and_skip_persisted_extension_loading() {
        let policy = kestrel_native_chromium_startup_policy(1, 0, 1, 1, 0, 0);
        assert_ne!(policy & APPEND_LIVE_EXTENSIONS_SWITCH, 0);
        assert_ne!(policy & APPEND_REMOTE_DEBUGGING_PIPE, 0);
        assert_eq!(policy & LOAD_PERSISTED_USER_EXTENSIONS, 0);

        let existing_switch = kestrel_native_chromium_startup_policy(1, 0, 1, 0, 1, 0);
        assert_ne!(existing_switch & APPEND_REMOTE_DEBUGGING_PIPE, 0);
        assert_eq!(existing_switch & LOAD_PERSISTED_USER_EXTENSIONS, 0);
    }

    #[test]
    fn desktop_ui_keeps_its_background_services_and_child_processes_get_no_policy() {
        let desktop_ui = kestrel_native_chromium_startup_policy(1, 0, 0, 0, 0, 1);
        assert_eq!(desktop_ui & APPEND_DISABLE_BACKGROUND_NETWORKING, 0);
        assert_eq!(desktop_ui & APPEND_DISABLE_COMPONENT_UPDATE, 0);
        assert_eq!(
            desktop_ui & APPEND_DISABLE_COMPONENT_EXTENSIONS_WITH_BACKGROUND_PAGES,
            0
        );

        assert_eq!(kestrel_native_chromium_startup_policy(0, 0, 1, 1, 1, 0), 0);
    }

    fn argv(arguments: &[&str]) -> (Vec<std::ffi::CString>, Vec<*mut c_char>) {
        let strings = arguments
            .iter()
            .map(|argument| std::ffi::CString::new(*argument).unwrap())
            .collect::<Vec<_>>();
        let mut pointers = strings
            .iter()
            .map(|argument| argument.as_ptr() as *mut c_char)
            .collect::<Vec<_>>();
        pointers.push(ptr::null_mut());
        (strings, pointers)
    }

    #[test]
    fn sandbox_override_is_allowed_only_in_explicit_development_mode() {
        assert_eq!(kestrel_native_sandbox_override_allowed(0), 1);
        assert_eq!(kestrel_native_sandbox_override_allowed(1), 0);
        assert_eq!(kestrel_native_sandbox_override_allowed(2), 0);
    }

    #[test]
    fn sandbox_override_request_recognizes_supported_switches_and_values() {
        for flag in [
            "--kestrel-allow-no-sandbox",
            "--kestrel-allow-no-sandbox=1",
            "--no-sandbox",
            "--no-sandbox=1",
        ] {
            let (_strings, mut pointers) = argv(&["Kestrel", flag]);
            assert_eq!(
                unsafe { kestrel_native_sandbox_override_requested(0, 2, pointers.as_mut_ptr()) },
                1
            );
            assert_eq!(
                unsafe { kestrel_native_sandbox_override_requested(1, 2, pointers.as_mut_ptr()) },
                0
            );
        }

        let (_strings, mut pointers) = argv(&["Kestrel", "--no-sandboxer"]);
        assert_eq!(
            unsafe { kestrel_native_sandbox_override_requested(0, 2, pointers.as_mut_ptr()) },
            0
        );
    }

    #[test]
    fn release_filter_removes_only_sandbox_overrides_and_updates_argc() {
        let (_strings, mut pointers) = argv(&[
            "Kestrel",
            "--no-sandbox",
            "--kestrel-profile=/tmp/profile",
            "--kestrel-allow-no-sandbox=1",
        ]);
        let mut argc = 4;
        assert_eq!(
            unsafe { kestrel_native_filter_sandbox_arguments(1, &mut argc, pointers.as_mut_ptr()) },
            2
        );
        assert_eq!(argc, 2);
        assert_eq!(
            unsafe { CStr::from_ptr(pointers[1]) }.to_bytes(),
            b"--kestrel-profile=/tmp/profile"
        );
        assert!(pointers[2].is_null());
    }

    #[test]
    fn development_filter_preserves_sandbox_diagnostic_arguments() {
        let (_strings, mut pointers) = argv(&["Kestrel", "--no-sandbox", "--profile=/tmp/profile"]);
        let original = pointers.clone();
        let mut argc = 3;
        assert_eq!(
            unsafe { kestrel_native_filter_sandbox_arguments(0, &mut argc, pointers.as_mut_ptr()) },
            0
        );
        assert_eq!(argc, 3);
        assert_eq!(pointers, original);
    }
}
