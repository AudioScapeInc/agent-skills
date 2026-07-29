#!/bin/sh
# headersHelper for the audioscape MCP server (see mcp.json). Claude Code runs
# this on every connect and re-runs it once after a 401/403, so this script is
# the whole token lifecycle: read the token file, refresh through the rotating
# refresh token when the access token is near expiry, emit the header.
#
# Deliberately POSIX sh + curl only — no runtime picker, no node/jq/lune.
# Output contract: a JSON object of header key/values on stdout, nothing else.
# Claude Code kills helpers at 10s; every network call here is capped well
# under that.
#
# Token file: ~/.audioscape/token.env, written by login.sh (device flow) and
# by the refresh path below. KEY=VALUE lines, 0600:
#   AUDIOSCAPE_ACCESS_TOKEN=...
#   AUDIOSCAPE_ACCESS_EXPIRES_AT=<epoch seconds>
#   AUDIOSCAPE_REFRESH_TOKEN=...

set -u

PORTAL="${AUDIOSCAPE_PORTAL_URL:-https://developer.audioscape.ai}"
CLIENT_ID="audioscape-plugin"
DIR="$HOME/.audioscape"
TOKEN_FILE="$DIR/token.env"
LOCK_DIR="$DIR/.refresh-lock"

emit() { printf '{"Authorization": "Bearer %s"}' "$1"; exit 0; }
emit_none() { printf '{}'; exit 0; }

[ -f "$TOKEN_FILE" ] || emit_none
# shellcheck disable=SC1090
. "$TOKEN_FILE" 2>/dev/null || emit_none
[ -n "${AUDIOSCAPE_ACCESS_TOKEN:-}" ] || emit_none

now=$(date +%s)
expires="${AUDIOSCAPE_ACCESS_EXPIRES_AT:-0}"

# Fresh enough (>2 min left) — no network needed.
if [ $((expires - now)) -gt 120 ]; then
  emit "$AUDIOSCAPE_ACCESS_TOKEN"
fi

[ -n "${AUDIOSCAPE_REFRESH_TOKEN:-}" ] || emit "$AUDIOSCAPE_ACCESS_TOKEN"

# Refresh tokens rotate on every use and reuse trips the theft detector
# (family revocation), so exactly one refresh may run at a time. mkdir is the
# portable atomic lock; a lock older than 30s is a crashed run — steal it.
if ! mkdir "$LOCK_DIR" 2>/dev/null; then
  lock_age=$(( now - $(stat -f %m "$LOCK_DIR" 2>/dev/null || stat -c %Y "$LOCK_DIR" 2>/dev/null || echo "$now") ))
  if [ "$lock_age" -lt 30 ]; then
    # Another invocation is refreshing. Wait briefly, then use whatever it wrote.
    i=0
    while [ $i -lt 8 ] && [ -d "$LOCK_DIR" ]; do sleep 1; i=$((i + 1)); done
    # shellcheck disable=SC1090
    . "$TOKEN_FILE" 2>/dev/null || emit_none
    emit "$AUDIOSCAPE_ACCESS_TOKEN"
  fi
  rm -rf "$LOCK_DIR"
  mkdir "$LOCK_DIR" 2>/dev/null || emit "$AUDIOSCAPE_ACCESS_TOKEN"
fi
trap 'rm -rf "$LOCK_DIR"' EXIT

response=$(curl -sS --max-time 6 -X POST \
  -H 'Content-Type: application/x-www-form-urlencoded' \
  --data "grant_type=refresh_token&client_id=$CLIENT_ID&refresh_token=$AUDIOSCAPE_REFRESH_TOKEN" \
  "$PORTAL/api/oauth/token" 2>/dev/null) || emit "$AUDIOSCAPE_ACCESS_TOKEN"

new_access=$(printf '%s' "$response" | sed -n 's/.*"access_token"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')
new_refresh=$(printf '%s' "$response" | sed -n 's/.*"refresh_token"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')
expires_in=$(printf '%s' "$response" | sed -n 's/.*"expires_in"[[:space:]]*:[[:space:]]*\([0-9][0-9]*\).*/\1/p')

if [ -z "$new_access" ] || [ -z "$new_refresh" ]; then
  # Refresh rejected (revoked, expired, family invalidated). Emit the stale
  # token — the server's 401 message tells the model to run /audioscape:login.
  emit "$AUDIOSCAPE_ACCESS_TOKEN"
fi

# Atomic replace: the rotated refresh token must never be lost half-written.
tmp="$TOKEN_FILE.tmp.$$"
umask 077
{
  printf 'AUDIOSCAPE_ACCESS_TOKEN=%s\n' "$new_access"
  printf 'AUDIOSCAPE_ACCESS_EXPIRES_AT=%s\n' "$((now + ${expires_in:-3600}))"
  printf 'AUDIOSCAPE_REFRESH_TOKEN=%s\n' "$new_refresh"
} > "$tmp"
mv "$tmp" "$TOKEN_FILE"

emit "$new_access"
