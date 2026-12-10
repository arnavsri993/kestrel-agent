#![deny(unsafe_op_in_unsafe_fn)]

use std::ffi::{c_void, CStr};
use std::os::raw::{c_char, c_int};
use std::sync::atomic::{AtomicU8, Ordering};

pub const LAUNCH_MODE_LEGACY: u32 = 0;
pub const LAUNCH_MODE_EXPLICIT_DESKTOP: u32 = 1;
pub const LAUNCH_MODE_DEFAULT_SHELL: u32 = 2;
pub const NATIVE_WINDOW_ORIGIN_TOP_LEFT: c_int = 0;
pub const NATIVE_WINDOW_ORIGIN_BOTTOM_LEFT: c_int = 1;

const WINDOW_PENDING: u8 = 0;
const WINDOW_OPEN: u8 = 1;
const WINDOW_CLOSING: u8 = 2;
const WINDOW_DESTROYED: u8 = 3;

/// Rust-owned lifecycle state shared by all native CEF window adapters.
///
/// Platform code creates this handle before asking CEF to open a window, then
/// reports CEF's real callbacks through the exported functions below.
pub struct KestrelNativeWindowLifecycle {
    state: AtomicU8,
}

#[unsafe(no_mangle)]
pub extern "C" fn kestrel_native_host_window_lifecycle_create() -> *mut KestrelNativeWindowLifecycle
{
    Box::into_raw(Box::new(KestrelNativeWindowLifecycle {
        state: AtomicU8::new(WINDOW_PENDING),
    }))
}

/// Record the CEF window's successful creation callback.
///
/// # Safety
/// `lifecycle` must be null or a live handle returned by
/// `kestrel_native_host_window_lifecycle_create` that has not been released.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kestrel_native_host_window_lifecycle_opened(
    lifecycle: *mut KestrelNativeWindowLifecycle,
) -> c_int {
    if lifecycle.is_null() {
        return 0;
    }
    // SAFETY: the caller guarantees this is a live Rust-created handle.
    let state = unsafe { &(*lifecycle).state };
    if state
        .compare_exchange(
            WINDOW_PENDING,
            WINDOW_OPEN,
            Ordering::AcqRel,
            Ordering::Acquire,
        )
        .is_ok()
    {
        1
    } else {
        0
    }
}

/// Record that CEF has approved closing the native window.
///
/// Repeated close requests are accepted while closing. A pending or destroyed
/// window cannot begin closing.
///
/// # Safety
/// `lifecycle` must be null or a live handle returned by
/// `kestrel_native_host_window_lifecycle_create` that has not been released.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kestrel_native_host_window_lifecycle_begin_close(
    lifecycle: *mut KestrelNativeWindowLifecycle,
) -> c_int {
    if lifecycle.is_null() {
        return 0;
    }
    // SAFETY: the caller guarantees this is a live Rust-created handle.
    let state = unsafe { &(*lifecycle).state };
    loop {
        match state.load(Ordering::Acquire) {
            WINDOW_OPEN => {
                if state
                    .compare_exchange(
                        WINDOW_OPEN,
                        WINDOW_CLOSING,
                        Ordering::AcqRel,
                        Ordering::Acquire,
                    )
                    .is_ok()
                {
                    return 1;
                }
            }
            WINDOW_CLOSING => return 1,
            _ => return 0,
        }
    }
}

/// Record CEF's final native window destruction callback.
///
/// # Safety
/// `lifecycle` must be null or a live handle returned by
/// `kestrel_native_host_window_lifecycle_create` that has not been released.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kestrel_native_host_window_lifecycle_destroyed(
    lifecycle: *mut KestrelNativeWindowLifecycle,
) -> c_int {
    if lifecycle.is_null() {
        return 0;
    }
    // SAFETY: the caller guarantees this is a live Rust-created handle.
    let state = unsafe { &(*lifecycle).state };
    loop {
        let current = state.load(Ordering::Acquire);
        match current {
            WINDOW_OPEN | WINDOW_CLOSING => {
                if state
                    .compare_exchange(
                        current,
                        WINDOW_DESTROYED,
                        Ordering::AcqRel,
                        Ordering::Acquire,
                    )
                    .is_ok()
                {
                    return 1;
                }
            }
            _ => return 0,
        }
    }
}

/// Release a lifecycle handle after the CEF window adapter no longer uses it.
///
/// # Safety
/// `lifecycle` must be null or a live handle returned by
/// `kestrel_native_host_window_lifecycle_create` that has not been released.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kestrel_native_host_window_lifecycle_release(
    lifecycle: *mut KestrelNativeWindowLifecycle,
) {
    if !lifecycle.is_null() {
        // SAFETY: the caller guarantees unique ownership of a live Rust handle.
        drop(unsafe { Box::from_raw(lifecycle) });
    }
}

/// Return the coordinate origin used by native child views on this target.
/// AppKit uses a bottom-left origin; Windows and GTK use top-left coordinates.
#[unsafe(no_mangle)]
pub extern "C" fn kestrel_native_host_window_coordinate_origin() -> c_int {
    if cfg!(target_os = "macos") {
        NATIVE_WINDOW_ORIGIN_BOTTOM_LEFT
    } else {
        NATIVE_WINDOW_ORIGIN_TOP_LEFT
    }
}

#[repr(C)]
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct NativeBrowserViewport {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
    pub visible: c_int,
}

const _: () = assert!(std::mem::size_of::<NativeBrowserViewport>() == 40);
const _: () = assert!(std::mem::offset_of!(NativeBrowserViewport, visible) == 32);

fn calculate_browser_viewport(
    container_width: f64,
    container_height: f64,
    requested_x: f64,
    requested_top: f64,
    requested_width: f64,
    requested_height: f64,
    requested_visible: c_int,
    native_window_origin: c_int,
) -> Option<NativeBrowserViewport> {
    let inputs = [
        container_width,
        container_height,
        requested_x,
        requested_top,
        requested_width,
        requested_height,
    ];
    if inputs.iter().any(|value| !value.is_finite())
        || container_width < 0.0
        || container_height < 0.0
    {
        return None;
    }

    let x = requested_x.clamp(0.0, container_width);
    let top = requested_top.clamp(0.0, container_height);
    let width = requested_width.clamp(0.0, container_width - x);
    let height = requested_height.clamp(0.0, container_height - top);
    let y = match native_window_origin {
        NATIVE_WINDOW_ORIGIN_TOP_LEFT => top,
        NATIVE_WINDOW_ORIGIN_BOTTOM_LEFT => container_height - top - height,
        _ => return None,
    };
    Some(NativeBrowserViewport {
        x,
        y,
        width,
        height,
        visible: i32::from(requested_visible != 0 && width > 0.0 && height > 0.0),
    })
}

/// Calculate clipped native browser-view bounds from renderer DIPs.
///
/// # Safety
/// `output` must point to writable storage for one `NativeBrowserViewport`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kestrel_native_host_browser_viewport_bounds(
    container_width: f64,
    container_height: f64,
    requested_x: f64,
    requested_top: f64,
    requested_width: f64,
    requested_height: f64,
    requested_visible: c_int,
    native_window_origin: c_int,
    output: *mut NativeBrowserViewport,
) -> c_int {
    if output.is_null() {
        return 0;
    }
    let Some(viewport) = calculate_browser_viewport(
        container_width,
        container_height,
        requested_x,
        requested_top,
        requested_width,
        requested_height,
        requested_visible,
        native_window_origin,
    ) else {
        // SAFETY: the caller guarantees writable output storage.
        unsafe { *output = NativeBrowserViewport::default() };
        return 0;
    };
    // SAFETY: the caller guarantees writable output storage.
    unsafe { *output = viewport };
    1
}

fn launch_mode_from_arguments(arguments: &[&[u8]]) -> u32 {
    let explicit_desktop = arguments
        .iter()
        .any(|argument| *argument == b"--kestrel-chromium-desktop");
    if explicit_desktop {
        return LAUNCH_MODE_EXPLICIT_DESKTOP;
    }
    if arguments
        .iter()
        .any(|argument| argument.starts_with(b"--kestrel-"))
    {
        LAUNCH_MODE_LEGACY
    } else {
        LAUNCH_MODE_DEFAULT_SHELL
    }
}

/// Select the native browser launch path using the existing command-line contract.
/// An exact explicit-desktop switch takes precedence; any other Kestrel switch
/// keeps the legacy diagnostic/fixture path from becoming the default shell.
///
/// # Safety
/// `argv` must point to `argc` readable pointers to valid null-terminated C
/// strings, as provided by the operating system process entrypoint.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kestrel_native_host_launch_mode(
    argc: c_int,
    argv: *mut *mut c_char,
) -> u32 {
    if argc < 1 || argv.is_null() {
        return LAUNCH_MODE_LEGACY;
    }

    let mut arguments = Vec::with_capacity(argc.saturating_sub(1) as usize);
    for index in 1..argc as usize {
        // SAFETY: the caller guarantees `argv` has `argc` readable entries.
        let argument = unsafe { *argv.add(index) };
        if argument.is_null() {
            continue;
        }
        // SAFETY: process argument entries are valid null-terminated strings.
        arguments.push(unsafe { CStr::from_ptr(argument) }.to_bytes());
    }
    launch_mode_from_arguments(&arguments)
}

// Keep the C++ host on one Rust ABI surface. This crate owns launch-mode and
// browser-viewport decisions and forwards lifecycle, policy, profile, and
// bridge calls to the independently testable implementation crates.
unsafe extern "C" {
    #[link_name = "kestrel_cef_execute_process"]
    fn cef_execute_process(
        args: *const c_void,
        application: *mut c_void,
        windows_sandbox_info: *mut c_void,
    ) -> c_int;
    #[link_name = "kestrel_cef_initialize"]
    fn cef_initialize(
        args: *const c_void,
        settings: *const c_void,
        application: *mut c_void,
        windows_sandbox_info: *mut c_void,
    ) -> c_int;
    #[link_name = "kestrel_cef_get_exit_code"]
    fn cef_get_exit_code() -> c_int;
    #[link_name = "kestrel_cef_run_message_loop"]
    fn cef_run_message_loop();
    #[link_name = "kestrel_cef_quit_message_loop"]
    fn cef_quit_message_loop();
    #[link_name = "kestrel_cef_shutdown"]
    fn cef_shutdown();

    #[link_name = "kestrel_native_external_url_is_allowed"]
    fn external_url_is_allowed(bytes: *const u8, length: usize) -> c_int;
    #[link_name = "kestrel_native_chromium_startup_policy"]
    fn chromium_startup_policy(
        browser_process: c_int,
        extension_workbench: c_int,
        user_extensions_enabled: c_int,
        live_extensions_enabled: c_int,
        live_extensions_switch_present: c_int,
        desktop_ui_path_present: c_int,
    ) -> u32;
    #[link_name = "kestrel_native_sandbox_override_allowed"]
    fn sandbox_override_allowed(release_build: c_int) -> c_int;
    #[link_name = "kestrel_native_sandbox_override_requested"]
    fn sandbox_override_requested(
        release_build: c_int,
        argc: c_int,
        argv: *mut *mut c_char,
    ) -> c_int;
    #[link_name = "kestrel_native_filter_sandbox_arguments"]
    fn filter_sandbox_arguments(
        release_build: c_int,
        argc: *mut c_int,
        argv: *mut *mut c_char,
    ) -> c_int;

    #[link_name = "kestrel_native_bridge_document_allowed"]
    fn bridge_document_allowed(
        is_main_frame: c_int,
        document_url: *const u8,
        document_url_length: usize,
        trusted_shell_url: *const u8,
        trusted_shell_url_length: usize,
    ) -> c_int;
    #[link_name = "kestrel_native_bridge_channel_allowed"]
    fn bridge_channel_allowed(channel: *const u8, length: usize) -> c_int;

    #[link_name = "kestrel_profile_reservation_acquire"]
    fn profile_reservation_acquire(
        path: *const u8,
        path_length: usize,
        error: *mut c_int,
    ) -> *mut c_void;
    #[link_name = "kestrel_profile_reservation_is_current"]
    fn profile_reservation_is_current(handle: *const c_void) -> c_int;
    #[link_name = "kestrel_profile_reservation_release"]
    fn profile_reservation_release(handle: *mut c_void);
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn kestrel_native_host_cef_execute_process(
    args: *const c_void,
    application: *mut c_void,
    windows_sandbox_info: *mut c_void,
) -> c_int {
    // SAFETY: the native CEF host owns these CEF pointers for the call.
    unsafe { cef_execute_process(args, application, windows_sandbox_info) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn kestrel_native_host_cef_initialize(
    args: *const c_void,
    settings: *const c_void,
    application: *mut c_void,
    windows_sandbox_info: *mut c_void,
) -> c_int {
    // SAFETY: the native CEF host owns these CEF pointers for the call.
    unsafe { cef_initialize(args, settings, application, windows_sandbox_info) }
}

#[unsafe(no_mangle)]
pub extern "C" fn kestrel_native_host_cef_get_exit_code() -> c_int {
    // SAFETY: the lifecycle implementation permits this after initialization failure.
    unsafe { cef_get_exit_code() }
}

#[unsafe(no_mangle)]
pub extern "C" fn kestrel_native_host_cef_run_message_loop() {
    // SAFETY: the lifecycle implementation enforces valid CEF state transitions.
    unsafe { cef_run_message_loop() }
}

#[unsafe(no_mangle)]
pub extern "C" fn kestrel_native_host_cef_quit_message_loop() {
    // SAFETY: the lifecycle implementation enforces valid CEF state transitions.
    unsafe { cef_quit_message_loop() }
}

#[unsafe(no_mangle)]
pub extern "C" fn kestrel_native_host_cef_shutdown() {
    // SAFETY: the lifecycle implementation enforces valid CEF state transitions.
    unsafe { cef_shutdown() }
}

/// Run the CEF message loop, perform native host cleanup, and then shut CEF down.
///
/// # Safety
/// `cleanup` must be a valid C ABI callback for this call and must not unwind
/// across the C ABI boundary. `context` must satisfy the callback's contract.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kestrel_native_host_cef_run_message_loop_with_cleanup(
    cleanup: unsafe extern "C" fn(*mut c_void),
    context: *mut c_void,
) {
    // SAFETY: the shared facade preserves the lifecycle's run/cleanup/shutdown order.
    unsafe { cef_run_message_loop() };
    // SAFETY: the caller guarantees the callback and context are valid.
    unsafe { cleanup(context) };
    // SAFETY: shutdown follows the completed message loop and native cleanup.
    unsafe { cef_shutdown() };
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn kestrel_native_host_external_url_is_allowed(
    bytes: *const u8,
    length: usize,
) -> c_int {
    // SAFETY: the caller supplies a readable byte range or null with zero length.
    unsafe { external_url_is_allowed(bytes, length) }
}

#[unsafe(no_mangle)]
pub extern "C" fn kestrel_native_host_chromium_startup_policy(
    browser_process: c_int,
    extension_workbench: c_int,
    user_extensions_enabled: c_int,
    live_extensions_enabled: c_int,
    live_extensions_switch_present: c_int,
    desktop_ui_path_present: c_int,
) -> u32 {
    // SAFETY: the callee reads only these scalar policy inputs.
    unsafe {
        chromium_startup_policy(
            browser_process,
            extension_workbench,
            user_extensions_enabled,
            live_extensions_enabled,
            live_extensions_switch_present,
            desktop_ui_path_present,
        )
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn kestrel_native_host_sandbox_override_allowed(release_build: c_int) -> c_int {
    // SAFETY: the callee reads only this scalar build-mode input.
    unsafe { sandbox_override_allowed(release_build) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn kestrel_native_host_sandbox_override_requested(
    release_build: c_int,
    argc: c_int,
    argv: *mut *mut c_char,
) -> c_int {
    // SAFETY: delegated contract requires argc readable null-terminated arguments.
    unsafe { sandbox_override_requested(release_build, argc, argv) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn kestrel_native_host_filter_sandbox_arguments(
    release_build: c_int,
    argc: *mut c_int,
    argv: *mut *mut c_char,
) -> c_int {
    // SAFETY: delegated contract requires writable argc and argv entries.
    unsafe { filter_sandbox_arguments(release_build, argc, argv) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn kestrel_native_host_bridge_document_allowed(
    is_main_frame: c_int,
    document_url: *const u8,
    document_url_length: usize,
    trusted_shell_url: *const u8,
    trusted_shell_url_length: usize,
) -> c_int {
    // SAFETY: the caller supplies both readable byte ranges or null with zero length.
    unsafe {
        bridge_document_allowed(
            is_main_frame,
            document_url,
            document_url_length,
            trusted_shell_url,
            trusted_shell_url_length,
        )
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn kestrel_native_host_bridge_channel_allowed(
    channel: *const u8,
    length: usize,
) -> c_int {
    // SAFETY: the caller supplies a readable byte range or null with zero length.
    unsafe { bridge_channel_allowed(channel, length) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn kestrel_native_host_profile_reservation_acquire(
    path: *const u8,
    path_length: usize,
    error: *mut c_int,
) -> *mut c_void {
    // SAFETY: the profile implementation validates the byte range and error pointer.
    unsafe { profile_reservation_acquire(path, path_length, error) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn kestrel_native_host_profile_reservation_is_current(
    handle: *const c_void,
) -> c_int {
    // SAFETY: the handle must have been returned by the acquire function.
    unsafe { profile_reservation_is_current(handle) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn kestrel_native_host_profile_reservation_release(handle: *mut c_void) {
    // SAFETY: the handle must have been returned by the acquire function and not released.
    unsafe { profile_reservation_release(handle) }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::atomic::{AtomicBool, AtomicU8, Ordering};

    static PROFILE_RELEASED: AtomicBool = AtomicBool::new(false);
    static LIFECYCLE_ORDER: AtomicU8 = AtomicU8::new(0);

    #[test]
    fn window_coordinate_origin_matches_native_platform_convention() {
        let expected = if cfg!(target_os = "macos") {
            NATIVE_WINDOW_ORIGIN_BOTTOM_LEFT
        } else {
            NATIVE_WINDOW_ORIGIN_TOP_LEFT
        };
        assert_eq!(kestrel_native_host_window_coordinate_origin(), expected);
    }

    #[test]
    fn launch_mode_preserves_explicit_and_legacy_selector_precedence() {
        assert_eq!(launch_mode_from_arguments(&[]), LAUNCH_MODE_DEFAULT_SHELL);
        assert_eq!(
            launch_mode_from_arguments(&[b"--remote-debugging-port=0"]),
            LAUNCH_MODE_DEFAULT_SHELL
        );
        assert_eq!(
            launch_mode_from_arguments(&[b"--kestrel-cache-path", b"/tmp/fixture"]),
            LAUNCH_MODE_LEGACY
        );
        assert_eq!(
            launch_mode_from_arguments(&[b"--kestrel-chromium-desktop"]),
            LAUNCH_MODE_EXPLICIT_DESKTOP
        );
        assert_eq!(
            launch_mode_from_arguments(&[
                b"--kestrel-cache-path",
                b"/tmp/fixture",
                b"--kestrel-chromium-desktop",
            ]),
            LAUNCH_MODE_EXPLICIT_DESKTOP
        );
        assert_eq!(
            launch_mode_from_arguments(&[b"--kestrel-chromium-desktop=1"]),
            LAUNCH_MODE_LEGACY
        );
    }

    #[test]
    fn launch_mode_ffi_reads_the_operating_system_argument_vector() {
        let strings = [
            std::ffi::CString::new("Kestrel").unwrap(),
            std::ffi::CString::new("--kestrel-chromium-desktop").unwrap(),
        ];
        let mut argv = strings
            .iter()
            .map(|argument| argument.as_ptr() as *mut c_char)
            .collect::<Vec<_>>();
        assert_eq!(
            unsafe { kestrel_native_host_launch_mode(argv.len() as c_int, argv.as_mut_ptr()) },
            LAUNCH_MODE_EXPLICIT_DESKTOP
        );
        assert_eq!(
            unsafe { kestrel_native_host_launch_mode(1, std::ptr::null_mut()) },
            LAUNCH_MODE_LEGACY
        );
    }

    #[test]
    fn browser_viewport_clips_renderer_bounds_and_converts_to_native_origin() {
        let mut viewport = NativeBrowserViewport::default();
        assert_eq!(
            unsafe {
                kestrel_native_host_browser_viewport_bounds(
                    100.0,
                    80.0,
                    10.0,
                    20.0,
                    200.0,
                    100.0,
                    1,
                    NATIVE_WINDOW_ORIGIN_BOTTOM_LEFT,
                    &mut viewport,
                )
            },
            1
        );
        assert_eq!(
            viewport,
            NativeBrowserViewport {
                x: 10.0,
                y: 0.0,
                width: 90.0,
                height: 60.0,
                visible: 1,
            }
        );
    }

    #[test]
    fn browser_viewport_preserves_top_left_origin_for_windows_and_linux_hosts() {
        let mut viewport = NativeBrowserViewport::default();
        assert_eq!(
            unsafe {
                kestrel_native_host_browser_viewport_bounds(
                    100.0,
                    80.0,
                    10.0,
                    20.0,
                    40.0,
                    30.0,
                    1,
                    NATIVE_WINDOW_ORIGIN_TOP_LEFT,
                    &mut viewport,
                )
            },
            1
        );
        assert_eq!(
            viewport,
            NativeBrowserViewport {
                x: 10.0,
                y: 20.0,
                width: 40.0,
                height: 30.0,
                visible: 1,
            }
        );
    }

    #[test]
    fn browser_viewport_rejects_unknown_native_origins() {
        let mut viewport = NativeBrowserViewport {
            x: 1.0,
            y: 2.0,
            width: 3.0,
            height: 4.0,
            visible: 1,
        };
        assert_eq!(
            unsafe {
                kestrel_native_host_browser_viewport_bounds(
                    100.0,
                    80.0,
                    10.0,
                    20.0,
                    40.0,
                    30.0,
                    1,
                    2,
                    &mut viewport,
                )
            },
            0
        );
        assert_eq!(viewport, NativeBrowserViewport::default());
    }

    #[test]
    fn browser_viewport_hides_empty_or_disabled_surfaces() {
        let mut viewport = NativeBrowserViewport::default();
        assert_eq!(
            unsafe {
                kestrel_native_host_browser_viewport_bounds(
                    100.0,
                    80.0,
                    100.0,
                    0.0,
                    20.0,
                    20.0,
                    1,
                    NATIVE_WINDOW_ORIGIN_BOTTOM_LEFT,
                    &mut viewport,
                )
            },
            1
        );
        assert_eq!(viewport.width, 0.0);
        assert_eq!(viewport.visible, 0);

        assert_eq!(
            unsafe {
                kestrel_native_host_browser_viewport_bounds(
                    100.0,
                    80.0,
                    5.0,
                    6.0,
                    20.0,
                    30.0,
                    0,
                    NATIVE_WINDOW_ORIGIN_BOTTOM_LEFT,
                    &mut viewport,
                )
            },
            1
        );
        assert_eq!(viewport.visible, 0);
    }

    #[test]
    fn browser_viewport_rejects_nonfinite_bounds_and_clears_output() {
        let mut viewport = NativeBrowserViewport {
            x: 1.0,
            y: 2.0,
            width: 3.0,
            height: 4.0,
            visible: 1,
        };
        assert_eq!(
            unsafe {
                kestrel_native_host_browser_viewport_bounds(
                    100.0,
                    80.0,
                    f64::NAN,
                    0.0,
                    20.0,
                    20.0,
                    1,
                    NATIVE_WINDOW_ORIGIN_BOTTOM_LEFT,
                    &mut viewport,
                )
            },
            0
        );
        assert_eq!(viewport, NativeBrowserViewport::default());
        assert_eq!(
            unsafe {
                kestrel_native_host_browser_viewport_bounds(
                    100.0,
                    80.0,
                    0.0,
                    0.0,
                    20.0,
                    20.0,
                    1,
                    NATIVE_WINDOW_ORIGIN_BOTTOM_LEFT,
                    std::ptr::null_mut(),
                )
            },
            0
        );
    }

    #[test]
    fn native_window_lifecycle_requires_open_close_and_destroy_order() {
        let lifecycle = kestrel_native_host_window_lifecycle_create();
        assert!(!lifecycle.is_null());
        assert_eq!(
            unsafe { kestrel_native_host_window_lifecycle_begin_close(lifecycle) },
            0
        );
        assert_eq!(
            unsafe { kestrel_native_host_window_lifecycle_destroyed(lifecycle) },
            0
        );
        assert_eq!(
            unsafe { kestrel_native_host_window_lifecycle_opened(lifecycle) },
            1
        );
        assert_eq!(
            unsafe { kestrel_native_host_window_lifecycle_opened(lifecycle) },
            0
        );
        assert_eq!(
            unsafe { kestrel_native_host_window_lifecycle_begin_close(lifecycle) },
            1
        );
        assert_eq!(
            unsafe { kestrel_native_host_window_lifecycle_begin_close(lifecycle) },
            1
        );
        assert_eq!(
            unsafe { kestrel_native_host_window_lifecycle_destroyed(lifecycle) },
            1
        );
        assert_eq!(
            unsafe { kestrel_native_host_window_lifecycle_destroyed(lifecycle) },
            0
        );
        unsafe { kestrel_native_host_window_lifecycle_release(lifecycle) };
        assert_eq!(
            unsafe { kestrel_native_host_window_lifecycle_opened(std::ptr::null_mut()) },
            0
        );
    }

    #[test]
    fn native_window_lifecycle_allows_orderly_host_shutdown_without_close_request() {
        let lifecycle = kestrel_native_host_window_lifecycle_create();
        assert_eq!(
            unsafe { kestrel_native_host_window_lifecycle_opened(lifecycle) },
            1
        );
        assert_eq!(
            unsafe { kestrel_native_host_window_lifecycle_destroyed(lifecycle) },
            1
        );
        unsafe { kestrel_native_host_window_lifecycle_release(lifecycle) };
    }

    #[unsafe(no_mangle)]
    extern "C" fn kestrel_cef_execute_process(
        _args: *const c_void,
        _application: *mut c_void,
        _windows_sandbox_info: *mut c_void,
    ) -> c_int {
        11
    }

    #[unsafe(no_mangle)]
    extern "C" fn kestrel_cef_initialize(
        _args: *const c_void,
        _settings: *const c_void,
        _application: *mut c_void,
        _windows_sandbox_info: *mut c_void,
    ) -> c_int {
        12
    }

    #[unsafe(no_mangle)]
    extern "C" fn kestrel_cef_get_exit_code() -> c_int {
        13
    }

    #[unsafe(no_mangle)]
    extern "C" fn kestrel_cef_run_message_loop() {
        assert_eq!(
            LIFECYCLE_ORDER.compare_exchange(0, 1, Ordering::AcqRel, Ordering::Acquire),
            Ok(0)
        );
    }

    #[unsafe(no_mangle)]
    extern "C" fn kestrel_cef_quit_message_loop() {}

    #[unsafe(no_mangle)]
    extern "C" fn kestrel_cef_shutdown() {
        assert!(matches!(LIFECYCLE_ORDER.swap(3, Ordering::AcqRel), 1 | 2));
    }

    unsafe extern "C" fn record_native_cleanup(context: *mut c_void) {
        assert!(context.is_null());
        assert_eq!(
            LIFECYCLE_ORDER.compare_exchange(1, 2, Ordering::AcqRel, Ordering::Acquire),
            Ok(1)
        );
    }

    #[unsafe(no_mangle)]
    extern "C" fn kestrel_native_external_url_is_allowed(
        _bytes: *const u8,
        length: usize,
    ) -> c_int {
        length as c_int
    }

    #[unsafe(no_mangle)]
    extern "C" fn kestrel_native_chromium_startup_policy(
        browser_process: c_int,
        extension_workbench: c_int,
        user_extensions_enabled: c_int,
        live_extensions_enabled: c_int,
        live_extensions_switch_present: c_int,
        desktop_ui_path_present: c_int,
    ) -> u32 {
        (browser_process
            + extension_workbench
            + user_extensions_enabled
            + live_extensions_enabled
            + live_extensions_switch_present
            + desktop_ui_path_present) as u32
    }

    #[unsafe(no_mangle)]
    extern "C" fn kestrel_native_sandbox_override_allowed(release_build: c_int) -> c_int {
        1 - release_build
    }

    #[unsafe(no_mangle)]
    extern "C" fn kestrel_native_sandbox_override_requested(
        release_build: c_int,
        argc: c_int,
        _argv: *mut *mut c_char,
    ) -> c_int {
        release_build + argc
    }

    #[unsafe(no_mangle)]
    extern "C" fn kestrel_native_filter_sandbox_arguments(
        release_build: c_int,
        argc: *mut c_int,
        _argv: *mut *mut c_char,
    ) -> c_int {
        if !argc.is_null() {
            // SAFETY: the test supplies a live writable integer.
            unsafe { *argc += release_build };
            // SAFETY: the test supplies a live writable integer.
            unsafe { *argc }
        } else {
            0
        }
    }

    #[unsafe(no_mangle)]
    extern "C" fn kestrel_native_bridge_document_allowed(
        is_main_frame: c_int,
        _document_url: *const u8,
        document_url_length: usize,
        _trusted_shell_url: *const u8,
        trusted_shell_url_length: usize,
    ) -> c_int {
        is_main_frame + document_url_length as c_int + trusted_shell_url_length as c_int
    }

    #[unsafe(no_mangle)]
    extern "C" fn kestrel_native_bridge_channel_allowed(
        _channel: *const u8,
        length: usize,
    ) -> c_int {
        length as c_int
    }

    #[unsafe(no_mangle)]
    extern "C" fn kestrel_profile_reservation_acquire(
        path: *const u8,
        _path_length: usize,
        error: *mut c_int,
    ) -> *mut c_void {
        if !error.is_null() {
            // SAFETY: the test supplies a live writable integer.
            unsafe { *error = 23 };
        }
        path as *mut u8 as *mut c_void
    }

    #[unsafe(no_mangle)]
    extern "C" fn kestrel_profile_reservation_is_current(handle: *const c_void) -> c_int {
        if handle.is_null() {
            0
        } else {
            1
        }
    }

    #[unsafe(no_mangle)]
    extern "C" fn kestrel_profile_reservation_release(_handle: *mut c_void) {
        PROFILE_RELEASED.store(true, Ordering::Release);
    }

    #[test]
    fn lifecycle_calls_forward_through_the_shared_host_surface() {
        assert_eq!(
            unsafe {
                kestrel_native_host_cef_execute_process(
                    std::ptr::null(),
                    std::ptr::null_mut(),
                    std::ptr::null_mut(),
                )
            },
            11
        );
        assert_eq!(
            unsafe {
                kestrel_native_host_cef_initialize(
                    std::ptr::null(),
                    std::ptr::null(),
                    std::ptr::null_mut(),
                    std::ptr::null_mut(),
                )
            },
            12
        );
        assert_eq!(kestrel_native_host_cef_get_exit_code(), 13);
        LIFECYCLE_ORDER.store(0, Ordering::Release);
        kestrel_native_host_cef_run_message_loop();
        kestrel_native_host_cef_quit_message_loop();
        kestrel_native_host_cef_shutdown();
        assert_eq!(LIFECYCLE_ORDER.load(Ordering::Acquire), 3);
        LIFECYCLE_ORDER.store(0, Ordering::Release);
        unsafe {
            kestrel_native_host_cef_run_message_loop_with_cleanup(
                record_native_cleanup,
                std::ptr::null_mut(),
            )
        };
        assert_eq!(LIFECYCLE_ORDER.load(Ordering::Acquire), 3);
    }

    #[test]
    fn policy_and_privileged_bridge_calls_forward_their_inputs() {
        let url = b"https://kestrel.test/";
        assert_eq!(
            unsafe { kestrel_native_host_external_url_is_allowed(url.as_ptr(), url.len()) },
            url.len() as c_int
        );
        assert_eq!(
            kestrel_native_host_chromium_startup_policy(1, 2, 3, 4, 5, 6),
            21
        );
        assert_eq!(kestrel_native_host_sandbox_override_allowed(0), 1);
        let argument = b"--no-sandbox\0";
        let mut argv = [
            argument.as_ptr() as *mut c_char,
            argument.as_ptr() as *mut c_char,
            argument.as_ptr() as *mut c_char,
            std::ptr::null_mut(),
        ];
        assert_eq!(
            unsafe { kestrel_native_host_sandbox_override_requested(2, 3, argv.as_mut_ptr()) },
            5
        );
        let mut argc = 1;
        let mut filter_argv = [argument.as_ptr() as *mut c_char, std::ptr::null_mut()];
        assert_eq!(
            unsafe {
                kestrel_native_host_filter_sandbox_arguments(1, &mut argc, filter_argv.as_mut_ptr())
            },
            2
        );
        assert_eq!(argc, 2);
        assert_eq!(
            unsafe {
                kestrel_native_host_bridge_document_allowed(
                    1,
                    b"doc".as_ptr(),
                    b"doc".len(),
                    b"shell".as_ptr(),
                    b"shell".len(),
                )
            },
            1 + 3 + 5
        );
        assert_eq!(
            unsafe { kestrel_native_host_bridge_channel_allowed(b"browser-event".as_ptr(), 13) },
            13
        );
    }

    #[test]
    fn profile_reservation_lifetime_forwards_through_the_shared_surface() {
        PROFILE_RELEASED.store(false, Ordering::Release);
        let mut error = 0;
        let path = b"/p";
        let handle = unsafe {
            kestrel_native_host_profile_reservation_acquire(path.as_ptr(), path.len(), &mut error)
        };
        assert_eq!(error, 23);
        assert_eq!(
            unsafe { kestrel_native_host_profile_reservation_is_current(handle) },
            1
        );
        unsafe { kestrel_native_host_profile_reservation_release(handle) };
        assert!(PROFILE_RELEASED.load(Ordering::Acquire));
    }
}
