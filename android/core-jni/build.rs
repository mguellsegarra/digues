use std::env;

fn main() {
    println!("cargo:rerun-if-env-changed=DIGUES_FFI_DIR");
    let dir = env::var("DIGUES_FFI_DIR").expect("Use scripts/build-core-android.sh");
    println!("cargo:rerun-if-changed={dir}/libdeltachat.rlib");
}
