#![deny(unsafe_op_in_unsafe_fn)]

use std::os::raw::c_int;
use std::slice;
use std::str;

const MAX_DOCUMENT_URL_BYTES: usize = 8 * 1024;
const MAX_CHANNEL_BYTES: usize = 64;

const ALLOWED_CHANNELS: [&str; 13] = [
    "browser-event",
    "window-focus",
    "password-prompt",
    "payment-prompt",
    "browser-command",
    "deep-link",
    "external-intake",
    "snapshot",
    "pet-status",
    "pet-activity",
    "runtime-event",
    "agent-stream",
    "local-runtime-progress",
];

fn trusted_shell_document_allowed(
    is_main_frame: bool,
    document_url: &str,
    trusted_shell_url: &str,
) -> bool {
    is_main_frame
        && !document_url.is_empty()
        && document_url.len() <= MAX_DOCUMENT_URL_BYTES
        && trusted_shell_url.len() <= MAX_DOCUMENT_URL_BYTES
        && document_url == trusted_shell_url
}

fn channel_allowed(channel: &str) -> bool {
    !channel.is_empty()
        && channel.len() <= MAX_CHANNEL_BYTES
        && ALLOWED_CHANNELS.contains(&channel)
}

/// Convert a bounded, readable UTF-8 byte range supplied by the C++ CEF adapter.
///
/// # Safety
/// For a non-null pointer, `bytes` must point to `length` readable bytes for the
/// duration of the call.
unsafe fn bounded_utf8<'a>(bytes: *const u8, length: usize, limit: usize) -> Option<&'a str> {
    if bytes.is_null() || length == 0 || length > limit {
        return None;
    }

    // SAFETY: The C++ adapter guarantees the input range is readable.
    let bytes = unsafe { slice::from_raw_parts(bytes, length) };
    str::from_utf8(bytes).ok()
}

/// Return one only for the exact trusted shell document in its top-level frame.
///
/// # Safety
/// Each non-null pointer must point to its declared number of readable bytes
/// for the duration of the call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kestrel_native_bridge_document_allowed(
    is_main_frame: c_int,
    document_url: *const u8,
    document_url_length: usize,
    trusted_shell_url: *const u8,
    trusted_shell_url_length: usize,
) -> c_int {
    let Some(document_url) = (unsafe {
        bounded_utf8(document_url, document_url_length, MAX_DOCUMENT_URL_BYTES)
    }) else {
        return 0;
    };
    let Some(trusted_shell_url) = (unsafe {
        bounded_utf8(
            trusted_shell_url,
            trusted_shell_url_length,
            MAX_DOCUMENT_URL_BYTES,
        )
    }) else {
        return 0;
    };

    c_int::from(trusted_shell_document_allowed(
        is_main_frame == 1,
        document_url,
        trusted_shell_url,
    ))
}

/// Return one only for a renderer subscription channel owned by Kestrel.
///
/// # Safety
/// For a non-null pointer, `channel` must point to `length` readable bytes for
/// the duration of the call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kestrel_native_bridge_channel_allowed(
    channel: *const u8,
    length: usize,
) -> c_int {
    let Some(channel) = (unsafe { bounded_utf8(channel, length, MAX_CHANNEL_BYTES) }) else {
        return 0;
    };

    c_int::from(channel_allowed(channel))
}

#[cfg(test)]
mod tests {
    use super::{
        channel_allowed, kestrel_native_bridge_channel_allowed,
        kestrel_native_bridge_document_allowed, trusted_shell_document_allowed,
        ALLOWED_CHANNELS,
    };

    #[test]
    fn trusted_document_requires_top_level_and_exact_url_match() {
        let shell_url = "file:///Applications/Kestrel.app/Contents/Resources/kestrel-shell/index.html";
        assert!(trusted_shell_document_allowed(true, shell_url, shell_url));
        assert!(!trusted_shell_document_allowed(false, shell_url, shell_url));
        for untrusted_url in [
            "file:///tmp/other.html",
            "https://example.com/",
            "chrome-extension://abcdefghijklmnopabcdefghijklmnop/popup.html",
        ] {
            assert!(
                !trusted_shell_document_allowed(true, untrusted_url, shell_url),
                "unexpectedly trusted {untrusted_url}"
            );
        }
        assert!(!trusted_shell_document_allowed(
            true,
            &format!("{shell_url}?untrusted=1"),
            shell_url
        ));
        assert!(!trusted_shell_document_allowed(true, "", shell_url));
    }

    #[test]
    fn accepts_only_the_existing_renderer_subscription_channels() {
        for channel in ALLOWED_CHANNELS {
            assert!(channel_allowed(channel), "expected {channel} to be allowed");
        }
        for channel in ["", "browser-event-extra", "Browser-event", "native-host-status"] {
            assert!(!channel_allowed(channel), "unexpectedly allowed {channel}");
        }
        assert!(!channel_allowed(&"x".repeat(65)));
    }

    #[test]
    fn ffi_fails_closed_for_subframes_invalid_utf8_and_bad_ranges() {
        let shell = b"file:///Kestrel/index.html";
        assert_eq!(
            unsafe {
                kestrel_native_bridge_document_allowed(
                    1,
                    shell.as_ptr(),
                    shell.len(),
                    shell.as_ptr(),
                    shell.len(),
                )
            },
            1
        );
        assert_eq!(
            unsafe {
                kestrel_native_bridge_document_allowed(
                    0,
                    shell.as_ptr(),
                    shell.len(),
                    shell.as_ptr(),
                    shell.len(),
                )
            },
            0
        );
        assert_eq!(
            unsafe {
                kestrel_native_bridge_document_allowed(
                    1,
                    [0xff].as_ptr(),
                    1,
                    shell.as_ptr(),
                    shell.len(),
                )
            },
            0
        );
        assert_eq!(
            unsafe {
                kestrel_native_bridge_channel_allowed(std::ptr::null(), 1)
            },
            0
        );
        assert_eq!(
            unsafe { kestrel_native_bridge_channel_allowed(b"browser-event".as_ptr(), 13) },
            1
        );
        assert_eq!(
            unsafe {
                kestrel_native_bridge_channel_allowed(
                    b"browser-eventx".as_ptr(),
                    b"browser-eventx".len(),
                )
            },
            0
        );
    }
}
