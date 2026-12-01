#!/bin/sh
# Builds the RPC server, the venv, missing fixtures and the peer account. Safe to re-run.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
core="$root/core-build/core"
venv="$root/core-build/test-peer-venv"
export PATH="$HOME/.cargo/bin:$PATH"
export RUSTUP_TOOLCHAIN=1.91.1 # same pin as chatmail-swift/scripts/build-core.sh

# From the core checkout, so its .cargo config applies.
(cd "$core" && CARGO_TARGET_DIR="$root/core-build/test-peer-target" \
  cargo build --locked --release -p deltachat-rpc-server)

[ -x "$venv/bin/python" ] || python3 -m venv "$venv"
if ! "$venv/bin/python" -c 'import deltachat_rpc_client' 2>/dev/null; then
  # Install from a copy: pip writes build files into the source tree.
  copy="$root/core-build/test-peer-client-src"
  mkdir -p "$copy"
  cp -R "$core/deltachat-rpc-client/." "$copy"
  "$venv/bin/pip" install --quiet "$copy"
fi

# WebRTC for `peer call`.
"$venv/bin/python" -c 'import aiortc' 2>/dev/null || "$venv/bin/pip" install --quiet aiortc

[ -f "$here/fixtures/voice.m4a" ] || python3 "$here/fixtures.py"

"$venv/bin/python" "$here/peer" init
