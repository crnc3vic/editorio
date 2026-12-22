// EditorioCore — the C border of the plugin engine
//
// Text crosses as pointer plus length, never as a C string, so a NUL in a document
// cuts nothing off. Requests and replies are JSON; the document text is a buffer of
// its own.

use std::panic::{catch_unwind, AssertUnwindSafe};
use std::sync::Mutex;
use std::time::Duration;

use super::engine::{Engine, Reply};

/// One plugin. Opaque to the app.
pub struct EditorioPlugin(Mutex<Option<Engine>>);

#[repr(C)]
pub struct FFIBuffer {
    pub bytes: *mut u8,
    pub len: u64,
    pub capacity: u64,
}

impl FFIBuffer {
    fn new(reply: &Reply) -> Self {
        let mut bytes = std::mem::ManuallyDrop::new(serde_json::to_vec(reply).unwrap_or_default());
        FFIBuffer {
            bytes: bytes.as_mut_ptr(),
            len: bytes.len() as u64,
            capacity: bytes.capacity() as u64,
        }
    }
}

/// # Safety
/// `bytes` must point to `len` readable bytes, or `len` must be 0.
unsafe fn text(bytes: *const u8, len: u64) -> String {
    if bytes.is_null() || len == 0 {
        return String::new();
    }
    String::from_utf8_lossy(unsafe { std::slice::from_raw_parts(bytes, len as usize) }).into_owned()
}

fn failure(error: &str) -> Reply {
    Reply {
        error: Some(error.into()),
        ..Reply::default()
    }
}

/// Starts a plugin and writes the first reply to `reply`. Returns NULL when the script
/// failed; the reply then says why.
///
/// # Safety
/// Each pointer must cover the length beside it. `reply` must be valid for one write; the
/// caller frees it with `editorio_buffer_free`.
#[no_mangle]
pub unsafe extern "C" fn editorio_plugin_open(
    script: *const u8,
    script_len: u64,
    storage: *const u8,
    storage_len: u64,
    time_limit_ms: u64,
    reply: *mut FFIBuffer,
) -> *mut EditorioPlugin {
    let (script, storage) = unsafe { (text(script, script_len), text(storage, storage_len)) };
    let limit = Duration::from_millis(time_limit_ms);
    let (engine, first) = catch_unwind(|| Engine::start(&script, &storage, limit))
        .unwrap_or_else(|_| (None, failure("the plugin engine failed")));
    unsafe { reply.write(FFIBuffer::new(&first)) };
    match engine {
        Some(engine) => Box::into_raw(Box::new(EditorioPlugin(Mutex::new(Some(engine))))),
        None => std::ptr::null_mut(),
    }
}

/// Runs one request (JSON) with the document's text. An engine that failed once stays closed.
///
/// # Safety
/// `plugin` must come from `editorio_plugin_open` and not be closed. Each pointer must cover
/// the length beside it. The caller frees the result with `editorio_buffer_free`.
#[no_mangle]
pub unsafe extern "C" fn editorio_plugin_call(
    plugin: *const EditorioPlugin,
    request: *const u8,
    request_len: u64,
    document: *const u8,
    document_len: u64,
) -> FFIBuffer {
    let Some(plugin) = (unsafe { plugin.as_ref() }) else {
        return FFIBuffer::new(&failure("the plugin is closed"));
    };
    let (request, document) = unsafe { (text(request, request_len), text(document, document_len)) };
    let Ok(request) = serde_json::from_str(&request) else {
        return FFIBuffer::new(&failure("the request is not valid"));
    };
    let mut slot = plugin
        .0
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner());
    let Some(mut engine) = slot.take() else {
        return FFIBuffer::new(&failure("the plugin is closed"));
    };
    let outcome = catch_unwind(AssertUnwindSafe(move || {
        let reply = engine.handle(request, document);
        (engine, reply)
    }));
    let reply = match outcome {
        Ok((engine, reply)) => {
            *slot = Some(engine);
            reply
        }
        Err(_) => failure("the plugin engine failed"),
    };
    FFIBuffer::new(&reply)
}

/// # Safety
/// `plugin` must come from `editorio_plugin_open`, and no call may be running or follow.
#[no_mangle]
pub unsafe extern "C" fn editorio_plugin_close(plugin: *mut EditorioPlugin) {
    if !plugin.is_null() {
        drop(unsafe { Box::from_raw(plugin) });
    }
}

/// # Safety
/// `buffer` must come from this module and be freed once.
#[no_mangle]
pub unsafe extern "C" fn editorio_buffer_free(buffer: FFIBuffer) {
    if !buffer.bytes.is_null() {
        drop(unsafe {
            Vec::from_raw_parts(buffer.bytes, buffer.len as usize, buffer.capacity as usize)
        });
    }
}
