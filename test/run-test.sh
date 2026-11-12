#!/usr/bin/env bash
# Copyright (c) 2026 kosa8. All rights reserved. Proprietary; see LICENSE.
#
# Runs the action's run.sh against a local mock of the API (mock-api.mjs).
# Needs bash, curl, jq and node.
#
#   bash test/run-test.sh

set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
RUN="$HERE/../run.sh"
WORK="$(mktemp -d)"
export MOCK_LOG="$WORK/calls.log"
: >"$MOCK_LOG"

node "$HERE/mock-api.mjs" >"$WORK/port" &
MOCK_PID=$!
trap 'kill $MOCK_PID 2>/dev/null; wait $MOCK_PID 2>/dev/null; rm -rf "$WORK"' EXIT
for _ in $(seq 50); do [ -s "$WORK/port" ] && break; sleep 0.1; done
PORT="$(head -1 "$WORK/port")"
[ -n "$PORT" ] || { echo "mock did not start"; exit 1; }

pass=0
fail() { echo "FAIL: $*"; echo "--- output"; cat "$WORK/out" || true; echo "--- calls"; cat "$MOCK_LOG"; exit 1; }

# run NAME KEY COMMAND [KEEP]: runs the action; sets RC and fills $WORK/out
# and $WORK/gh_out (GITHUB_OUTPUT).
run() {
  : >"$MOCK_LOG"; : >"$WORK/gh_out"
  set +e
  KOSA8_API_URL="http://127.0.0.1:$PORT" KOSA8_API_KEY="$2" INPUT_COMMAND="$3" INPUT_TEMPLATE="python" \
    INPUT_TIMEOUT="60" INPUT_KEEP="${4:-false}" INPUT_FAIL_ON_ERROR="true" GITHUB_OUTPUT="$WORK/gh_out" \
    bash "$RUN" >"$WORK/out" 2>&1
  RC=$?
  set -e
  echo "--- $1: exit $RC"
}

run "success" k8c_live_ok 'echo "hi there" && uname'
[ "$RC" = 0 ] || fail "success exited $RC"
grep -qx 'exit-code=0' "$WORK/gh_out" || fail "no exit-code output"
grep -qx 'sandbox-id=sbx_mock1' "$WORK/gh_out" || fail "no sandbox-id output"
grep -q 'ran: echo "hi there" && uname' "$WORK/out" || fail "stdout not printed"
grep -q '^POST /v1/sandboxes {"ttl_s":360,"template":"python"}' "$MOCK_LOG" || fail "create body (ttl backstop, template)"
grep -q '^POST /v1/sandboxes/sbx_mock1/exec {"cmd":\["sh","-c","echo \\"hi there\\" && uname"\]}' "$MOCK_LOG" || fail "exec body"
grep -q '^DELETE /v1/sandboxes/sbx_mock1' "$MOCK_LOG" || fail "not deleted"
grep -q 'k8c_live_ok' "$WORK/out" && ! grep -q '::add-mask::k8c_live_ok' "$WORK/out" && fail "key printed"
pass=$((pass + 1))

run "failing command" k8c_live_ok 'exit 3'
[ "$RC" = 3 ] || fail "failing command exited $RC, want 3"
grep -qx 'exit-code=3' "$WORK/gh_out" || fail "exit-code=3 missing"
grep -q 'boom' "$WORK/out" || fail "stderr not printed"
grep -q '^DELETE /v1/sandboxes/sbx_mock1' "$MOCK_LOG" || fail "not deleted after a failure"
pass=$((pass + 1))

run "keep" k8c_live_ok 'true' true
[ "$RC" = 0 ] || fail "keep exited $RC"
grep -q '^DELETE' "$MOCK_LOG" && fail "deleted although keep is true"
grep -q '^POST /v1/sandboxes {"template":"python"}' "$MOCK_LOG" || fail "kept sandbox should have no ttl"
pass=$((pass + 1))

run "payment required" k8c_live_unpaid 'true'
[ "$RC" != 0 ] || fail "402 did not fail the step"
grep -q 'HTTP 402 payment_required' "$WORK/out" || fail "402 not explained"
grep -q 'https://app.kosa8.com/#usage' "$WORK/out" || fail "upgrade_url not shown"
grep -q '^DELETE' "$MOCK_LOG" && fail "nothing was created, nothing to delete"
pass=$((pass + 1))

run "bad key" not-a-key 'true'
[ "$RC" != 0 ] || fail "a bad key did not fail"
[ -s "$MOCK_LOG" ] && fail "called the API with a bad key"
pass=$((pass + 1))

echo "ok: $pass cases"
