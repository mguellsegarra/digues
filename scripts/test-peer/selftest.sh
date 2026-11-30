#!/bin/sh
# Exercises every command between two throwaway peers (no simulator). Takes a few minutes.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
build=$(cd "$here/../.." && pwd)/core-build
app="$build/test-peer-selftest-app"   # plays the app user, in echo mode
peer="$build/test-peer-selftest-peer" # the peer under test
p() { PEER_DATA="$peer" "$here/peer" "$@"; }

PEER_DATA="$app" "$here/peer" init
invite=$(DC_ACCOUNTS_PATH="$app/accounts" "$build/test-peer-venv/bin/python" -c '
import sys
from deltachat_rpc_client import DeltaChat, Rpc
with Rpc(rpc_server_path=sys.argv[1]) as rpc:
    print(DeltaChat(rpc).get_all_accounts()[0].get_qr_code())
' "$build/test-peer-target/release/deltachat-rpc-server")

PEER_DATA="$app" "$here/peer" echo >"$app/echo.log" 2>&1 &
echo_pid=$!
trap 'kill $echo_pid 2>/dev/null || true' EXIT

p join "$invite"
for kind in image gif video file audio voice; do p send "$kind"; done
p send text "selftest text"
p send image "selftest caption"
sleep 20 # let the echoes arrive
p reply "selftest reply"
p react "🔥"
p burst 3
p send text "to be edited"
p edit "selftest edited"
p send text "to be deleted"
p delete-for-all
sleep 20
status=$(p status)
echo "$status"

kill $echo_pid
wait $echo_pid || true
trap - EXIT
cat "$app/echo.log"
echo "$status" | grep -q "app .*echo: " || { echo "FAIL: no echo received" >&2; exit 1; }
grep -q "^stopped" "$app/echo.log" || { echo "FAIL: echo did not stop cleanly" >&2; exit 1; }
grep -q "Video" "$app/echo.log" && ! grep -q "\[Video" "$app/echo.log" ||
  { echo "FAIL: echo did not wait for the video download" >&2; exit 1; }
! grep -q "failed" "$app/echo.log" || { echo "FAIL: echo errors" >&2; exit 1; }
echo "selftest OK"
