#!/usr/bin/env bash
# Copyright (c) 2026 kosa8. All rights reserved. Proprietary; see LICENSE.
#
# The kosa8ai/sandbox-action action: create a kosa8 Cloud sandbox, run one command in
# it, print its output, set the exit-code and sandbox-id outputs, and delete
# the sandbox unless keep is true. Pure bash + curl + jq.
#
# Reads: KOSA8_API_KEY, KOSA8_API_URL, INPUT_COMMAND, INPUT_TEMPLATE,
# INPUT_TIMEOUT, INPUT_KEEP, INPUT_FAIL_ON_ERROR, GITHUB_OUTPUT.

set -euo pipefail

API="${KOSA8_API_URL:-https://api.kosa8.com}"
API="${API%/}"
KEY="${KOSA8_API_KEY:-}"
TIMEOUT="${INPUT_TIMEOUT:-600}"
KEEP="${INPUT_KEEP:-false}"
FAIL_ON_ERROR="${INPUT_FAIL_ON_ERROR:-true}"
OUT="${GITHUB_OUTPUT:-/dev/null}"

die() { echo "::error title=kosa8 sandbox::$*"; exit 1; }

command -v curl >/dev/null || die "curl is not installed on this runner"
command -v jq >/dev/null || die "jq is not installed on this runner"
[ -n "$KEY" ] || die "api-key is empty; pass it from a secret: api-key: \${{ secrets.KOSA8_API_KEY }}"
case "$KEY" in k8c_live_*) ;; *) die "api-key is not a kosa8 Cloud API key (it starts with k8c_live_)";; esac
echo "::add-mask::$KEY"
[ -n "${INPUT_COMMAND:-}" ] || die "command is empty"
case "$TIMEOUT" in ''|*[!0-9]*) die "timeout must be a whole number of seconds";; esac

TMP="$(mktemp -d)"
SBX=""
cleanup() {
  if [ -n "$SBX" ] && [ "$KEEP" != "true" ]; then
    if curl -sS -o /dev/null -w '%{http_code}' --max-time 60 -X DELETE "$API/v1/sandboxes/$SBX" \
        -H "Authorization: Bearer $KEY" >"$TMP/del" 2>/dev/null && [ "$(cat "$TMP/del")" = "200" ]; then
      echo "Deleted sandbox $SBX."
    else
      echo "::warning title=kosa8 sandbox::could not delete $SBX; it deletes itself at its TTL, or remove it at https://app.kosa8.com/app#sandboxes"
    fi
  fi
  rm -rf "$TMP"
}
trap cleanup EXIT

# api METHOD PATH [BODY]: the response body goes to $TMP/body and the HTTP
# status is printed.
api() {
  local args=(-sS -o "$TMP/body" -w '%{http_code}' --max-time "$4" -X "$1" "$API$2"
    -H "Authorization: Bearer $KEY" -H "Content-Type: application/json" -H "User-Agent: kosa8-sandbox-action/1")
  [ -n "$3" ] && args+=(--data-binary "$3")
  # On a timeout or a refused connection curl still prints 000.
  curl "${args[@]}" 2>"$TMP/curl.err" || true
}

# refused STATUS WHAT: explain an error answer, with the 402's message for
# the person and the page to fix it, then fail.
refused() {
  local code msg agent url
  code="$(jq -r '.error // "error"' "$TMP/body" 2>/dev/null || echo error)"
  msg="$(jq -r '.message // empty' "$TMP/body" 2>/dev/null || true)"
  agent="$(jq -r '.agent_message // empty' "$TMP/body" 2>/dev/null || true)"
  url="$(jq -r '.upgrade_url // empty' "$TMP/body" 2>/dev/null || true)"
  [ -n "$msg" ] || msg="$(head -c 500 "$TMP/body" 2>/dev/null || true)"
  if [ "$1" = "402" ]; then
    die "$2: HTTP 402 $code: ${agent:-$msg}${url:+ ($url)}"
  fi
  die "$2: HTTP $1 $code: $msg"
}

# Create. Unless kept, it carries a TTL as a backstop for a cancelled job.
if [ "$KEEP" = "true" ]; then
  BODY="$(jq -cn --arg t "${INPUT_TEMPLATE:-}" '{} + (if $t != "" then {template: $t} else {} end)')"
else
  BODY="$(jq -cn --arg t "${INPUT_TEMPLATE:-}" --argjson ttl "$((TIMEOUT + 300))" '{ttl_s: $ttl} + (if $t != "" then {template: $t} else {} end)')"
fi
STATUS="$(api POST /v1/sandboxes "$BODY" 120)"
[ "$STATUS" = "201" ] || refused "$STATUS" "could not create a sandbox"
SBX="$(jq -r '.sandbox.id' "$TMP/body")"
case "$SBX" in sbx_*) ;; *) SBX=""; die "the API did not return a sandbox id";; esac
echo "sandbox-id=$SBX" >>"$OUT"
echo "Sandbox $SBX ($(jq -r '.sandbox.template + " in " + (.sandbox.region // "default region")' "$TMP/body"))."

# Run. The API returns the output when the command finishes.
BODY="$(jq -cn --arg c "$INPUT_COMMAND" '{cmd: ["sh", "-c", $c]}')"
STATUS="$(api POST "/v1/sandboxes/$SBX/exec" "$BODY" "$((TIMEOUT + 30))")"
if [ "$STATUS" = "000" ]; then
  die "the command did not finish within ${TIMEOUT}s"
fi
[ "$STATUS" = "200" ] || refused "$STATUS" "could not run the command"
EXIT="$(jq -r '.exit // "null"' "$TMP/body")"
echo "::group::stdout"
jq -j '.stdout // ""' "$TMP/body"
echo
echo "::endgroup::"
if [ -n "$(jq -r '.stderr // ""' "$TMP/body")" ]; then
  echo "::group::stderr"
  jq -j '.stderr // ""' "$TMP/body" >&2
  echo >&2
  echo "::endgroup::"
fi
[ "$EXIT" = "null" ] && EXIT=1
echo "exit-code=$EXIT" >>"$OUT"
echo "Exit code $EXIT."
if [ "$EXIT" != "0" ] && [ "$FAIL_ON_ERROR" = "true" ]; then
  echo "::error title=kosa8 sandbox::the command exited $EXIT"
  exit "$EXIT"
fi
