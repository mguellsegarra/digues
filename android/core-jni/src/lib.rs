use deltachat_ffi::{
    dc_accounts_maybe_network, dc_accounts_maybe_network_lost, dc_accounts_new,
    dc_accounts_start_io, dc_accounts_stop_io, dc_accounts_t, dc_accounts_unref, dc_jsonrpc_init,
    dc_jsonrpc_instance_t, dc_jsonrpc_next_response, dc_jsonrpc_request, dc_jsonrpc_unref,
    dc_str_unref,
};
use jni::{
    JNIEnv,
    objects::{JByteArray, JObject},
    sys::{jboolean, jbyteArray, jlong},
};
use std::{
    collections::HashMap,
    ffi::{CStr, CString},
    ptr,
    sync::{
        Arc, LazyLock, Mutex,
        atomic::{AtomicI64, Ordering},
    },
};

struct Session {
    accounts: *const dc_accounts_t,
    rpc: *mut dc_jsonrpc_instance_t,
}

// The accounts manager is thread-safe. Kotlin gives the response channel a single reader.
unsafe impl Send for Session {}
unsafe impl Sync for Session {}

impl Drop for Session {
    fn drop(&mut self) {
        unsafe {
            dc_jsonrpc_unref(self.rpc);
            dc_accounts_unref(self.accounts);
        }
    }
}

static NEXT: AtomicI64 = AtomicI64::new(1);
static SESSIONS: LazyLock<Mutex<HashMap<i64, Arc<Session>>>> = LazyLock::new(Mutex::default);

fn session(id: jlong) -> Option<Arc<Session>> {
    SESSIONS.lock().ok()?.get(&id).cloned()
}

fn utf8(env: &JNIEnv, bytes: JByteArray) -> Option<CString> {
    CString::new(env.convert_byte_array(bytes).ok()?).ok()
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_dev_ondori_digues_core_Native_open(
    env: JNIEnv,
    _: JObject,
    path: JByteArray,
) -> jlong {
    let Some(dir) = utf8(&env, path) else {
        return 0;
    };
    let accounts = unsafe { dc_accounts_new(dir.as_ptr(), 1) };
    if accounts.is_null() {
        return 0;
    }
    let rpc = unsafe { dc_jsonrpc_init(accounts) };
    if rpc.is_null() {
        unsafe { dc_accounts_unref(accounts) };
        return 0;
    }
    let session = Arc::new(Session { accounts, rpc });
    let id = NEXT.fetch_add(1, Ordering::Relaxed);
    let Ok(mut map) = SESSIONS.lock() else {
        return 0;
    };
    map.insert(id, session);
    id
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_dev_ondori_digues_core_Native_request(
    env: JNIEnv,
    _: JObject,
    id: jlong,
    bytes: JByteArray,
) -> jboolean {
    let (Some(s), Some(json)) = (session(id), utf8(&env, bytes)) else {
        return 0;
    };
    unsafe { dc_jsonrpc_request(s.rpc, json.as_ptr()) };
    1
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_dev_ondori_digues_core_Native_nextResponse(
    env: JNIEnv,
    _: JObject,
    id: jlong,
) -> jbyteArray {
    let Some(s) = session(id) else {
        return ptr::null_mut();
    };
    let data = unsafe { dc_jsonrpc_next_response(s.rpc) };
    if data.is_null() {
        return ptr::null_mut();
    }
    let result = env.byte_array_from_slice(unsafe { CStr::from_ptr(data) }.to_bytes());
    unsafe { dc_str_unref(data) };
    result.map(|a| a.into_raw()).unwrap_or(ptr::null_mut())
}

macro_rules! accounts_fn {
    ($entry:ident, $ffi:ident) => {
        #[unsafe(no_mangle)]
        pub extern "system" fn $entry(_: JNIEnv, _: JObject, id: jlong) {
            if let Some(s) = session(id) {
                unsafe { $ffi(s.accounts) };
            }
        }
    };
}
accounts_fn!(
    Java_dev_ondori_digues_core_Native_startIo,
    dc_accounts_start_io
);
accounts_fn!(
    Java_dev_ondori_digues_core_Native_stopIo,
    dc_accounts_stop_io
);
accounts_fn!(
    Java_dev_ondori_digues_core_Native_maybeNetwork,
    dc_accounts_maybe_network
);
accounts_fn!(
    Java_dev_ondori_digues_core_Native_networkLost,
    dc_accounts_maybe_network_lost
);

#[unsafe(no_mangle)]
pub extern "system" fn Java_dev_ondori_digues_core_Native_close(_: JNIEnv, _: JObject, id: jlong) {
    let removed = SESSIONS.lock().ok().and_then(|mut map| map.remove(&id));
    if let Some(s) = removed {
        // Wake a blocked reader. Its Arc holds both native handles until recv returns.
        let wake = cr#"{"jsonrpc":"2.0","id":0,"method":"get_all_account_ids","params":[]}"#;
        unsafe {
            dc_jsonrpc_request(s.rpc, wake.as_ptr());
            dc_accounts_stop_io(s.accounts);
        }
    }
}
