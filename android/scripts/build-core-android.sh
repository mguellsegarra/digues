#!/usr/bin/env bash
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
core=${CHATMAIL_CORE:-"$HOME/.t3/projects/parla-ios/core-build/core"}
pin=189c007b9a343eb4639892fc3defafbf9f367da3
if [[ $(git -C "$core" rev-parse HEAD) != "$pin" ]] || ! git -C "$core" diff --quiet HEAD --; then
    echo "Set CHATMAIL_CORE to a clean chatmail/core checkout at $pin" >&2
    exit 1
fi

export PATH="$HOME/.cargo/bin:$PATH"
export ANDROID_NDK_ROOT="${ANDROID_HOME:-$HOME/Library/Android/sdk}/ndk/27.1.12297006"
case "$(uname -s)" in
  Darwin) host=darwin-x86_64 ;;
  Linux) host=linux-x86_64 ;;
  *) echo "Unsupported NDK host" >&2; exit 1 ;;
esac
bin="$ANDROID_NDK_ROOT/toolchains/llvm/prebuilt/$host/bin"
export PATH="$bin:$PATH"
export ANDROID_NDK_HOME="$ANDROID_NDK_ROOT"
export CC_aarch64_linux_android="$bin/aarch64-linux-android26-clang"
export CXX_aarch64_linux_android="$bin/aarch64-linux-android26-clang++"
export AR_aarch64_linux_android="$bin/llvm-ar"
export CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER="$CC_aarch64_linux_android"
export CARGO_TARGET_AARCH64_LINUX_ANDROID_RUSTFLAGS="-C link-arg=-Wl,-z,max-page-size=16384"
export CFLAGS_aarch64_linux_android="-D__ANDROID_API__=26"
export CARGO_TARGET_DIR="$root/build/native"
target=aarch64-linux-android
export DIGUES_FFI_DIR="$CARGO_TARGET_DIR/$target/release"
# Upstream ships cdylib/staticlib. Compile its unmodified FFI as an rlib so JNI and
# core link one Rust runtime and the compiler checks the FFI signatures.
cargo rustc --crate-type=rlib --config profile.release.lto=false --manifest-path "$core/Cargo.toml" --locked --release --target "$target" -p deltachat_ffi
cargo rustc --manifest-path "$root/core-jni/Cargo.toml" --locked --release --target "$target" -- \
    -L "dependency=$DIGUES_FFI_DIR/deps" --extern "deltachat_ffi=$DIGUES_FFI_DIR/libdeltachat.rlib"
dest="$root/app/src/main/jniLibs/arm64-v8a"
mkdir -p "$dest"
install -m 644 "$DIGUES_FFI_DIR/libdigues_core.so" "$dest/libdigues_core.so"
"$bin/llvm-readelf" -d "$dest/libdigues_core.so" | grep NEEDED
