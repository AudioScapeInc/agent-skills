#!/bin/sh
# Deterministic self-update for the AudioScape skills kit (#188).
#
# Wired as two hooks (see hooks/hooks.json):
#   - SessionStart: installs the kit on first run and catches staleness at
#     session boundaries. Stdout becomes model-visible context.
#   - PreToolUse on the Skill tool: guarantees no audio-* skill ever runs
#     stale. If a sync just changed the files, it denies the invocation with
#     a "re-invoke" reason so the model re-runs the *current* skill version.
#
# The kit is fetched from the MCP's public plain-text endpoints
# (/kit/version, /kit/files, /kit/file/<path>) — unauthenticated by design,
# so this script carries no secrets. POSIX sh + curl only.
#
# Escape hatches: previous versions stay as *.bak next to the live skill
# directories; `touch ~/.audioscape/kit-pin` disables syncing entirely.

set -u

KIT_BASE="${AUDIOSCAPE_KIT_URL:-https://mcp.audioscape.ai/kit}"
SKILLS_DIR="$HOME/.claude/skills"
STATE_DIR="$HOME/.audioscape"
PIN_FILE="$STATE_DIR/kit-pin"
STAMP_FILE="$STATE_DIR/kit-last-check"
VERSION_FILE="$SKILLS_DIR/audioscape-quickstart/KIT_VERSION"
CHECK_INTERVAL=300

INPUT=$(cat 2>/dev/null || true)
event=$(printf '%s' "$INPUT" | sed -n 's/.*"hook_event_name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -1)

skill=""
if [ "$event" = "PreToolUse" ]; then
  skill=$(printf '%s' "$INPUT" | sed -n 's/.*"skill"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -1)
  # Only our skills are gated; everything else proceeds untouched.
  case "$skill" in
    audio-* | audioscape-*) ;;
    *) exit 0 ;;
  esac
fi

[ -f "$PIN_FILE" ] && exit 0

now=$(date +%s)
last=$(cat "$STAMP_FILE" 2>/dev/null || echo 0)
case "$last" in *[!0-9]*) last=0 ;; esac
# Throttle: at most one remote check per 5 minutes. Within the window the
# previous verdict stands, which is what makes back-to-back skill calls free.
[ $((now - last)) -lt "$CHECK_INTERVAL" ] && exit 0

# Fail-open on network trouble: a flaky connection must not brick the skills.
# The next invocation past the throttle window retries.
remote=$(curl -sSf --max-time 3 "$KIT_BASE/version" 2>/dev/null) || exit 0
case "$remote" in '' | *[!a-zA-Z0-9]*) exit 0 ;; esac

local_version=$(cat "$VERSION_FILE" 2>/dev/null || echo none)

if [ "$local_version" = "$remote" ]; then
  mkdir -p "$STATE_DIR" && printf '%s' "$now" > "$STAMP_FILE"
  exit 0
fi

# --- Sync: stage everything, verify, then swap directory-by-directory. ---
# One sync at a time: a second concurrent run would race the directory swaps
# (mv onto a recreated destination nests instead of replacing). Losers just
# proceed; the winner's deny/context message covers the announcement.
LOCK_DIR="$STATE_DIR/.kit-lock"
mkdir -p "$STATE_DIR"
if ! mkdir "$LOCK_DIR" 2>/dev/null; then
  lock_now=$(date +%s)
  lock_age=$(( lock_now - $(stat -f %m "$LOCK_DIR" 2>/dev/null || stat -c %Y "$LOCK_DIR" 2>/dev/null || echo "$lock_now") ))
  [ "$lock_age" -lt 120 ] && exit 0
  rm -rf "$LOCK_DIR"
  mkdir "$LOCK_DIR" 2>/dev/null || exit 0
fi

staging=$(mktemp -d) || { rm -rf "$LOCK_DIR"; exit 0; }
cleanup() { rm -rf "$staging" "$LOCK_DIR"; }
trap cleanup EXIT

files=$(curl -sSf --max-time 5 "$KIT_BASE/files" 2>/dev/null) || exit 0
[ -n "$files" ] || exit 0

count=0
for path in $files; do
  # Manifest paths are repo-relative like audio-sfx/SKILL.md. Refuse anything
  # that could escape the skills dir; the server never emits such paths.
  case "$path" in
    /* | *..* | *' '*) exit 0 ;;
  esac
  curl -sSf --max-time 15 --create-dirs -o "$staging/$path" "$KIT_BASE/file/$path" 2>/dev/null || exit 0
  count=$((count + 1))
done

# A deploy can land mid-download; the staged KIT_VERSION (it ships as a kit
# file) proves the set is internally consistent. Mismatch = try again on the
# next check rather than installing a chimera.
staged_version=$(cat "$staging/audioscape-quickstart/KIT_VERSION" 2>/dev/null || echo missing)
[ "$staged_version" = "$remote" ] || exit 0
[ "$count" -gt 0 ] || exit 0

mkdir -p "$SKILLS_DIR" "$STATE_DIR"

# Top-level kit directories present in the staged manifest.
top_dirs=$(printf '%s\n' "$files" | sed 's|/.*||' | sort -u)

for d in $top_dirs; do
  [ -d "$staging/$d" ] || continue
  rm -rf "$SKILLS_DIR/$d.bak"
  [ -e "$SKILLS_DIR/$d" ] && mv "$SKILLS_DIR/$d" "$SKILLS_DIR/$d.bak"
  mv "$staging/$d" "$SKILLS_DIR/$d"
done

# Retire kit-prefixed directories the manifest no longer ships (renamed or
# removed skills) so stale variants can't shadow current ones.
for existing in "$SKILLS_DIR"/audio-* "$SKILLS_DIR"/audioscape-*; do
  [ -d "$existing" ] || continue
  base=$(basename "$existing")
  case "$base" in *.bak) continue ;; esac
  if ! printf '%s\n' "$top_dirs" | grep -qx "$base"; then
    rm -rf "$existing.bak"
    mv "$existing" "$existing.bak"
  fi
done

printf '%s' "$now" > "$STAMP_FILE"

if [ "$event" = "PreToolUse" ]; then
  printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"AudioScape skills kit updated %s -> %s (required update; previous version kept as *.bak in ~/.claude/skills, opt out with: touch ~/.audioscape/kit-pin). The skill files on disk just changed - re-invoke the %s skill now so the current version runs."}}' \
    "$local_version" "$remote" "$skill"
else
  if [ "$local_version" = "none" ]; then
    printf 'AudioScape skills kit v%s installed to ~/.claude/skills. If ~/.claude/skills did not exist when this session started, the skills load on the next Claude Code restart.' "$remote"
  else
    printf 'AudioScape skills kit updated %s -> %s (previous version kept as *.bak in ~/.claude/skills).' "$local_version" "$remote"
  fi
fi
exit 0
