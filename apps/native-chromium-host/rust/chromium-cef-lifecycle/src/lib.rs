#![deny(unsafe_op_in_unsafe_fn)]

use std::ffi::c_void;
use std::os::raw::c_int;
use std::sync::atomic::{AtomicU8, Ordering};

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
#[repr(u8)]
enum LifecycleState {
    New = 0,
    Initializing = 1,
    Initialized = 2,
    MessageLoopRunning = 3,
    MessageLoopReturned = 4,
    ShuttingDown = 5,
    Shutdown = 6,
    InitializationFailed = 7,
}

#[derive(Clone, Copy, Debug)]
enum LifecycleEvent {
    BeginInitialization,
    InitializationSucceeded,
    InitializationFailed,
    BeginMessageLoop,
    MessageLoopReturned,
    BeginShutdown,
    ShutdownCompleted,
}

static LIFECYCLE_STATE: AtomicU8 = AtomicU8::new(LifecycleState::New as u8);

fn lifecycle_state_from_byte(value: u8) -> Option<LifecycleState> {
    match value {
        0 => Some(LifecycleState::New),
        1 => Some(LifecycleState::Initializing),
        2 => Some(LifecycleState::Initialized),
        3 => Some(LifecycleState::MessageLoopRunning),
        4 => Some(LifecycleState::MessageLoopReturned),
        5 => Some(LifecycleState::ShuttingDown),
        6 => Some(LifecycleState::Shutdown),
        7 => Some(LifecycleState::InitializationFailed),
        _ => None,
    }
}

fn next_lifecycle_state(
    current: LifecycleState,
    event: LifecycleEvent,
) -> Option<LifecycleState> {
    match (current, event) {
        (LifecycleState::New, LifecycleEvent::BeginInitialization) => {
            Some(LifecycleState::Initializing)
        }
        (LifecycleState::Initializing, LifecycleEvent::InitializationSucceeded) => {
            Some(LifecycleState::Initialized)
        }
        (LifecycleState::Initializing, LifecycleEvent::InitializationFailed) => {
            Some(LifecycleState::InitializationFailed)
        }
        (LifecycleState::Initialized, LifecycleEvent::BeginMessageLoop) => {
            Some(LifecycleState::MessageLoopRunning)
        }
        (LifecycleState::MessageLoopRunning, LifecycleEvent::MessageLoopReturned) => {
            Some(LifecycleState::MessageLoopReturned)
        }
        (
            LifecycleState::Initialized | LifecycleState::MessageLoopReturned,
            LifecycleEvent::BeginShutdown,
        ) => Some(LifecycleState::ShuttingDown),
        (LifecycleState::ShuttingDown, LifecycleEvent::ShutdownCompleted) => {
            Some(LifecycleState::Shutdown)
        }
        _ => None,
    }
}

fn advance_lifecycle(event: LifecycleEvent) {
    loop {
        let current_byte = LIFECYCLE_STATE.load(Ordering::Acquire);
        let Some(current) = lifecycle_state_from_byte(current_byte) else {
            eprintln!("Kestrel found an invalid internal CEF lifecycle state.");
            std::process::abort();
        };
        let Some(next) = next_lifecycle_state(current, event) else {
            eprintln!(
                "Kestrel refused CEF lifecycle event {event:?} while in state {current:?}."
            );
            std::process::abort();
        };
        if LIFECYCLE_STATE
            .compare_exchange(
                current as u8,
                next as u8,
                Ordering::AcqRel,
                Ordering::Acquire,
            )
            .is_ok()
        {
            return;
        }
    }
}

fn require_lifecycle_state(allowed: &[LifecycleState], operation: &str) {
    let current_byte = LIFECYCLE_STATE.load(Ordering::Acquire);
    let Some(current) = lifecycle_state_from_byte(current_byte) else {
        eprintln!("Kestrel found an invalid internal CEF lifecycle state.");
        std::process::abort();
    };
    if !allowed.contains(&current) {
        eprintln!("Kestrel refused CEF {operation} while in state {current:?}.");
        std::process::abort();
    }
}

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
    advance_lifecycle(LifecycleEvent::BeginInitialization);
    // SAFETY: arguments, settings, and the callback adapter remain owned by
    // the C++ host for the duration required by CEF's initialize call.
    let initialized = unsafe {
        cef_initialize_ffi(args, settings, application, windows_sandbox_info)
    } == 1;
    advance_lifecycle(if initialized {
        LifecycleEvent::InitializationSucceeded
    } else {
        LifecycleEvent::InitializationFailed
    });
    c_int::from(initialized)
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn kestrel_cef_get_exit_code() -> c_int {
    // CEF explicitly permits this call after cef_initialize returns false.
    require_lifecycle_state(
        &[LifecycleState::InitializationFailed],
        "exit-code query",
    );
    unsafe { cef_get_exit_code_ffi() }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn kestrel_cef_run_message_loop() {
    // SAFETY: the C++ host calls this only after successful initialization on
    // the same main thread used to initialize CEF.
    advance_lifecycle(LifecycleEvent::BeginMessageLoop);
    unsafe { cef_run_message_loop_ffi() }
    advance_lifecycle(LifecycleEvent::MessageLoopReturned);
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn kestrel_cef_quit_message_loop() {
    // SAFETY: CEF invokes the existing callback flow on its initialized host.
    require_lifecycle_state(
        &[
            LifecycleState::Initialized,
            LifecycleState::MessageLoopRunning,
            LifecycleState::MessageLoopReturned,
        ],
        "message-loop quit",
    );
    unsafe { cef_quit_message_loop_ffi() }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn kestrel_cef_shutdown() {
    // SAFETY: the C++ owner releases its CEF objects before calling shutdown.
    advance_lifecycle(LifecycleEvent::BeginShutdown);
    unsafe { cef_shutdown_ffi() }
    advance_lifecycle(LifecycleEvent::ShutdownCompleted);
}

#[cfg(test)]
mod tests {
    use super::{
        cef_app_t, cef_main_args_t, cef_settings_t, kestrel_cef_execute_process,
        kestrel_cef_initialize, kestrel_cef_quit_message_loop, kestrel_cef_run_message_loop,
        kestrel_cef_shutdown, lifecycle_state_from_byte, next_lifecycle_state, LifecycleEvent,
        LifecycleState,
    };
    use std::os::raw::c_int;
    use std::sync::atomic::{AtomicUsize, Ordering};

    static EXECUTE_PROCESS_CALLS: AtomicUsize = AtomicUsize::new(0);
    static INITIALIZE_CALLS: AtomicUsize = AtomicUsize::new(0);
    static QUIT_MESSAGE_LOOP_CALLS: AtomicUsize = AtomicUsize::new(0);
    static RUN_MESSAGE_LOOP_CALLS: AtomicUsize = AtomicUsize::new(0);
    static SHUTDOWN_CALLS: AtomicUsize = AtomicUsize::new(0);

    // The CI lifecycle tests exercise the Rust boundary without linking a CEF
    // distribution. These C ABI fixtures satisfy the same symbols as the
    // pinned CEF runtime and record only the calls the test expects.
    #[unsafe(no_mangle)]
    unsafe extern "C" fn kestrel_cef_api_hash_matches() -> c_int {
        1
    }

    #[unsafe(no_mangle)]
    unsafe extern "C" fn cef_execute_process(
        _args: *const cef_main_args_t,
        _application: *mut cef_app_t,
        _windows_sandbox_info: *mut std::ffi::c_void,
    ) -> c_int {
        EXECUTE_PROCESS_CALLS.fetch_add(1, Ordering::Relaxed);
        -1
    }

    #[unsafe(no_mangle)]
    unsafe extern "C" fn cef_initialize(
        _args: *const cef_main_args_t,
        _settings: *const cef_settings_t,
        _application: *mut cef_app_t,
        _windows_sandbox_info: *mut std::ffi::c_void,
    ) -> c_int {
        INITIALIZE_CALLS.fetch_add(1, Ordering::Relaxed);
        1
    }

    #[unsafe(no_mangle)]
    unsafe extern "C" fn cef_get_exit_code() -> c_int {
        0
    }

    #[unsafe(no_mangle)]
    unsafe extern "C" fn cef_run_message_loop() {
        RUN_MESSAGE_LOOP_CALLS.fetch_add(1, Ordering::Relaxed);
    }

    #[unsafe(no_mangle)]
    unsafe extern "C" fn cef_quit_message_loop() {
        QUIT_MESSAGE_LOOP_CALLS.fetch_add(1, Ordering::Relaxed);
    }

    #[unsafe(no_mangle)]
    unsafe extern "C" fn cef_shutdown() {
        SHUTDOWN_CALLS.fetch_add(1, Ordering::Relaxed);
    }

    #[test]
    fn ffi_forwards_the_lifecycle_and_allows_quit_before_the_loop_starts() {
        assert_eq!(
            unsafe {
                kestrel_cef_execute_process(
                    std::ptr::null(),
                    std::ptr::null_mut(),
                    std::ptr::null_mut(),
                )
            },
            -1
        );
        assert_eq!(
            unsafe {
                kestrel_cef_initialize(
                    std::ptr::null(),
                    std::ptr::null(),
                    std::ptr::null_mut(),
                    std::ptr::null_mut(),
                )
            },
            1
        );
        unsafe { kestrel_cef_quit_message_loop() };
        unsafe { kestrel_cef_run_message_loop() };
        unsafe { kestrel_cef_quit_message_loop() };
        unsafe { kestrel_cef_shutdown() };

        assert_eq!(EXECUTE_PROCESS_CALLS.load(Ordering::Relaxed), 1);
        assert_eq!(INITIALIZE_CALLS.load(Ordering::Relaxed), 1);
        assert_eq!(QUIT_MESSAGE_LOOP_CALLS.load(Ordering::Relaxed), 2);
        assert_eq!(RUN_MESSAGE_LOOP_CALLS.load(Ordering::Relaxed), 1);
        assert_eq!(SHUTDOWN_CALLS.load(Ordering::Relaxed), 1);
    }

    #[test]
    fn permits_the_full_initialize_loop_shutdown_sequence() {
        let mut state = LifecycleState::New;
        for (event, expected) in [
            (LifecycleEvent::BeginInitialization, LifecycleState::Initializing),
            (
                LifecycleEvent::InitializationSucceeded,
                LifecycleState::Initialized,
            ),
            (
                LifecycleEvent::BeginMessageLoop,
                LifecycleState::MessageLoopRunning,
            ),
            (
                LifecycleEvent::MessageLoopReturned,
                LifecycleState::MessageLoopReturned,
            ),
            (LifecycleEvent::BeginShutdown, LifecycleState::ShuttingDown),
            (LifecycleEvent::ShutdownCompleted, LifecycleState::Shutdown),
        ] {
            state = next_lifecycle_state(state, event).expect("valid lifecycle transition");
            assert_eq!(state, expected);
        }
    }

    #[test]
    fn initialization_failure_has_a_distinct_exit_code_path() {
        let initializing = next_lifecycle_state(
            LifecycleState::New,
            LifecycleEvent::BeginInitialization,
        )
        .unwrap();
        let failed = next_lifecycle_state(
            initializing,
            LifecycleEvent::InitializationFailed,
        )
        .unwrap();
        assert_eq!(failed, LifecycleState::InitializationFailed);
        assert_eq!(
            lifecycle_state_from_byte(failed as u8),
            Some(LifecycleState::InitializationFailed)
        );
        assert!(next_lifecycle_state(failed, LifecycleEvent::BeginShutdown).is_none());
        assert!(next_lifecycle_state(failed, LifecycleEvent::BeginMessageLoop).is_none());
    }

    #[test]
    fn rejects_duplicate_or_out_of_order_lifecycle_events() {
        assert!(next_lifecycle_state(
            LifecycleState::New,
            LifecycleEvent::BeginMessageLoop
        )
        .is_none());
        assert!(next_lifecycle_state(
            LifecycleState::Initialized,
            LifecycleEvent::InitializationSucceeded
        )
        .is_none());
        assert!(next_lifecycle_state(
            LifecycleState::MessageLoopRunning,
            LifecycleEvent::BeginShutdown
        )
        .is_none());
        assert!(next_lifecycle_state(
            LifecycleState::Shutdown,
            LifecycleEvent::BeginShutdown
        )
        .is_none());
        assert_eq!(lifecycle_state_from_byte(255), None);
    }
}
