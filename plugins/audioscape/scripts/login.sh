#!/bin/sh
# AudioScape sign-in — OAuth device authorization grant (RFC 8628).
# Prints a short code the user enters at developer.audioscape.ai/activate in
# their browser, then polls the token endpoint until approved and writes the
# token file that headers-helper.sh serves to the audioscape MCP server.
#
# Only two things ever cross the terminal/browser boundary: a short static URL
# and an 8-char code. There is no long sign-in link to truncate, no localhost
# callback, and it works over SSH. POSIX sh + curl only.

set -u

PORTAL="${AUDIOSCAPE_PORTAL_URL:-https://developer.audioscape.ai}"
CLIENT_ID="audioscape-plugin"
SCOPE="catalog:read"
DIR="$HOME/.audioscape"
TOKEN_FILE="$DIR/token.env"

json_field() { printf '%s' "$1" | sed -n "s/.*\"$2\"[[:space:]]*:[[:space:]]*\"\([^\"]*\)\".*/\1/p"; }
json_number() { printf '%s' "$1" | sed -n "s/.*\"$2\"[[:space:]]*:[[:space:]]*\([0-9][0-9]*\).*/\1/p"; }

start=$(curl -sS --max-time 10 -X POST \
  -H 'Content-Type: application/x-www-form-urlencoded' \
  --data "client_id=$CLIENT_ID&scope=$(printf '%s' "$SCOPE" | sed 's/ /%20/g')" \
  "$PORTAL/api/oauth/device_authorization") || {
  echo "ERROR: could not reach $PORTAL — check your network and try again." >&2
  exit 1
}

device_code=$(json_field "$start" device_code)
user_code=$(json_field "$start" user_code)
verify_uri=$(json_field "$start" verification_uri)
verify_uri_complete=$(json_field "$start" verification_uri_complete)
interval=$(json_number "$start" interval)
expires_in=$(json_number "$start" expires_in)

if [ -z "$device_code" ] || [ -z "$user_code" ]; then
  echo "ERROR: unexpected response starting sign-in:" >&2
  printf '%s\n' "$start" >&2
  exit 1
fi

interval=${interval:-5}
expires_in=${expires_in:-900}

cat <<BANNER

  ────────────────────────────────────────────────────
   Sign in to AudioScape

   1. Open:   $verify_uri
   2. Enter:  $user_code

   One-line alternative: $verify_uri_complete

   Waiting for approval (code expires in $((expires_in / 60)) minutes)...
  ────────────────────────────────────────────────────

BANNER

deadline=$(( $(date +%s) + expires_in ))
grant='urn:ietf:params:oauth:grant-type:device_code'

while [ "$(date +%s)" -lt "$deadline" ]; do
  sleep "$interval"
  poll=$(curl -sS --max-time 10 -X POST \
    -H 'Content-Type: application/x-www-form-urlencoded' \
    --data "grant_type=$grant&client_id=$CLIENT_ID&device_code=$device_code" \
    "$PORTAL/api/oauth/token" 2>/dev/null) || continue

  access=$(json_field "$poll" access_token)
  if [ -n "$access" ]; then
    refresh=$(json_field "$poll" refresh_token)
    token_ttl=$(json_number "$poll" expires_in)
    umask 077
    mkdir -p "$DIR"
    tmp="$TOKEN_FILE.tmp.$$"
    {
      printf 'AUDIOSCAPE_ACCESS_TOKEN=%s\n' "$access"
      printf 'AUDIOSCAPE_ACCESS_EXPIRES_AT=%s\n' "$(( $(date +%s) + ${token_ttl:-3600} ))"
      printf 'AUDIOSCAPE_REFRESH_TOKEN=%s\n' "$refresh"
    } > "$tmp"
    mv "$tmp" "$TOKEN_FILE"
    echo "Signed in. The audioscape MCP server picks the new credentials up"
    echo "automatically on its next call (Claude Code re-runs the header helper"
    echo "after an auth failure). If tools still report auth errors, run /mcp"
    echo "and reconnect the audioscape server."
    exit 0
  fi

  error=$(json_field "$poll" error)
  case "$error" in
    authorization_pending) ;;
    slow_down) interval=$((interval + 5)) ;;
    expired_token)
      echo "ERROR: the code expired before it was approved. Re-run sign-in for a fresh code." >&2
      exit 1
      ;;
    access_denied)
      echo "Sign-in was denied in the browser. Nothing was granted." >&2
      exit 1
      ;;
    *)
      echo "ERROR: unexpected response while waiting for approval:" >&2
      printf '%s\n' "$poll" >&2
      exit 1
      ;;
  esac
done

echo "ERROR: the code expired before it was approved. Re-run sign-in for a fresh code." >&2
exit 1
