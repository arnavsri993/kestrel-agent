use std::slice;
use std::str;
use url::Url;

const MAX_URL_BYTES: usize = 8192;

fn http_authority(input: &str) -> Option<&str> {
    let (scheme, remainder) = input.split_once(':')?;
    if !scheme.eq_ignore_ascii_case("http") && !scheme.eq_ignore_ascii_case("https") {
        return None;
    }
    let authority_and_path = remainder.strip_prefix("//")?;
    Some(
        authority_and_path
            .split(['/', '?', '#'])
            .next()
            .unwrap_or_default(),
    )
}

fn is_allowed_url(input: &str) -> bool {
    if input.len() > MAX_URL_BYTES
        || input
            .chars()
            .any(|character| character.is_whitespace() || character.is_control())
    {
        return false;
    }

    let Some(authority) = http_authority(input) else {
        return false;
    };
    if authority.is_empty() || authority.contains('@') {
        return false;
    }

    let Ok(url) = Url::parse(input) else {
        return false;
    };
    matches!(url.scheme(), "http" | "https")
        && url.host_str().is_some_and(|host| !host.is_empty())
        && url.username().is_empty()
        && url.password().is_none()
}

/// Returns one when a UTF-8 URL is an allowed external browser URL, otherwise zero.
///
/// # Safety
/// For non-null pointers, `bytes` must point to `length` readable bytes for the
/// duration of the call.
#[no_mangle]
pub unsafe extern "C" fn kestrel_native_external_url_is_allowed(
    bytes: *const u8,
    length: usize,
) -> i32 {
    if bytes.is_null() || length == 0 || length > MAX_URL_BYTES {
        return 0;
    }

    // SAFETY: The caller guarantees that the input range is readable.
    let bytes = unsafe { slice::from_raw_parts(bytes, length) };
    let Ok(input) = str::from_utf8(bytes) else {
        return 0;
    };
    i32::from(is_allowed_url(input))
}

#[cfg(test)]
mod tests {
    use super::{is_allowed_url, kestrel_native_external_url_is_allowed};

    #[test]
    fn allows_http_and_https_with_hosts() {
        assert!(is_allowed_url("https://example.com/path?q=1"));
        assert!(is_allowed_url("http://example.com/"));
        assert!(is_allowed_url("HTTPS://example.com/path"));
    }

    #[test]
    fn rejects_other_schemes_missing_authorities_and_user_info() {
        for input in [
            "file:///tmp/a",
            "chrome://settings/",
            "https:///missing",
            "https:example.com",
            "https://user:pass@example.com/",
            "https://user@example.com/",
            "https://@example.com/",
            "https://example.com@attacker.test/",
        ] {
            assert!(!is_allowed_url(input), "unexpectedly allowed {input}");
        }
    }

    #[test]
    fn rejects_whitespace_control_characters_and_oversized_urls() {
        assert!(!is_allowed_url("https://example.com/a b"));
        assert!(!is_allowed_url("https://example.com/a\n"));
        assert!(!is_allowed_url(&format!(
            "https://example.com/{}",
            "a".repeat(8200)
        )));
    }

    #[test]
    fn ffi_rejects_invalid_ranges_and_non_utf8_input() {
        assert_eq!(
            unsafe { kestrel_native_external_url_is_allowed(std::ptr::null(), 1) },
            0
        );
        assert_eq!(
            unsafe { kestrel_native_external_url_is_allowed(b"".as_ptr(), 0) },
            0
        );
        assert_eq!(
            unsafe { kestrel_native_external_url_is_allowed([0xff].as_ptr(), 1) },
            0
        );
        assert_eq!(
            unsafe {
                kestrel_native_external_url_is_allowed(
                    b"https://example.com/".as_ptr(),
                    b"https://example.com/".len(),
                )
            },
            1
        );
    }
}
