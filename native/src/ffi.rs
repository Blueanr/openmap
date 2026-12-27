use std::ffi::{c_char, CStr, CString};
use std::panic::catch_unwind;

/// # Safety
/// A non-null input must remain a valid, immutable C string for this call.
#[no_mangle]
pub unsafe extern "C" fn zetu_call(request: *const c_char) -> *mut c_char {
    // Never unwind into Dart. Never echo input (including file or location data)
    // in an error result.
    let reply = catch_unwind(|| {
        if request.is_null() {
            return None;
        }
        let bytes = unsafe { CStr::from_ptr(request) }.to_bytes();
        if bytes.len() > 64 * 1024 {
            return None;
        }
        let input = serde_json::from_slice(bytes).ok()?;
        let output =
            super::dispatch(input).unwrap_or_else(|error| serde_json::json!({ "error": error }));
        CString::new(serde_json::to_vec(&output).ok()?).ok()
    });
    reply
        .ok()
        .flatten()
        .unwrap_or_else(|| CString::new(r#"{"error":"请求数据无效，请重新选择"}"#).unwrap())
        .into_raw()
}

/// # Safety
/// A non-null pointer must be the original unmodified, unfreed result of
/// `zetu_call`. After this call the caller must no longer access the string.
#[no_mangle]
pub unsafe extern "C" fn zetu_free(response: *mut c_char) {
    if !response.is_null() {
        unsafe { drop(CString::from_raw(response)) };
    }
}
