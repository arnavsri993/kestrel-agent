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
}
