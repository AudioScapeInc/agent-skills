#!/bin/sh
# Reset all AudioScape state on this machine so the next session starts like a
# brand-new user — built for early-access testing (re-running onboarding from
# scratch). POSIX sh + curl only.
#
# What it does, in order:
#   1. Revokes the OAuth grant server-side (best effort — RFC 7009 revoke of
#      the stored refresh token, which also deactivates the MCP API key).
#   2. Deletes ~/.audioscape (token, kit stamps, pin).
#   3. Deletes the installed AudioScape skills and their *.bak backups from
#      ~/.claude/skills.
#
# The plugin itself stays installed: on the next Claude Code session the
# kit-sync hook reinstalls the skills fresh, and /audioscape:login signs in
# again — i.e. the full new-user path.

set -u

PORTAL="${AUDIOSCAPE_PORTAL_URL:-https://developer.audioscape.ai}"
CLIENT_ID="audioscape-plugin"
DIR="$HOME/.audioscape"
TOKEN_FILE="$DIR/token.env"
SKILLS_DIR="$HOME/.claude/skills"

if [ -f "$TOKEN_FILE" ]; then
  # shellcheck disable=SC1090
  . "$TOKEN_FILE" 2>/dev/null || true
  if [ -n "${AUDIOSCAPE_REFRESH_TOKEN:-}" ]; then
    # RFC 7009 responds 200 whether or not the token was live; failure here
    # (offline) is non-fatal — the local wipe still makes this machine fresh
    # and the server-side grant can be revoked from /keys in the portal.
    if curl -sS --max-time 8 -X POST \
      -H 'Content-Type: application/x-www-form-urlencoded' \
      --data "token=$AUDIOSCAPE_REFRESH_TOKEN&token_type_hint=refresh_token&client_id=$CLIENT_ID" \
      "$PORTAL/api/oauth/revoke" >/dev/null 2>&1; then
      echo "Server-side grant revoked (MCP API key deactivated)."
    else
      echo "WARNING: could not reach $PORTAL to revoke the grant — revoke it from $PORTAL/keys if needed."
    fi
  fi
fi

rm -rf "$DIR"
echo "Removed ~/.audioscape (token, kit state, pin)."

removed=0
for d in "$SKILLS_DIR"/audio-* "$SKILLS_DIR"/audioscape-*; do
  [ -e "$d" ] || continue
  rm -rf "$d"
  removed=$((removed + 1))
done
echo "Removed $removed AudioScape skill directories (including *.bak backups) from ~/.claude/skills."

echo
echo "Reset complete. To start as a new user: restart Claude Code (the skills"
echo "reinstall automatically at session start), then run /audioscape:login."
