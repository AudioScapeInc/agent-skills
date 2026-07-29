# AudioScape plugin for Claude Code

One install gets you the AudioScape catalog MCP server, device-flow sign-in,
and the self-updating `audio-*` skills.

Requires Claude Code v2.1.195 or later (plugin `headersHelper` support).

## Install

```
/plugin marketplace add AudioScapeInc/agent-skills
/plugin install audioscape@audioscape
```

Then sign in:

```
/audioscape:login
```

You'll get a short code to enter at
[developer.audioscape.ai/activate](https://developer.audioscape.ai/activate)
in your browser — no URLs to copy out of the terminal, works over SSH.

## What's inside

- **`mcp.json`** — the `audioscape` MCP server (`https://mcp.audioscape.ai`)
  with a `headersHelper` that serves and refreshes your OAuth token from
  `~/.audioscape/token.env` (0600; refresh tokens rotate on every use).
- **`scripts/login.sh`** — RFC 8628 device-flow sign-in. POSIX sh + curl,
  no other runtime needed.
- **`hooks/`** — the kit-sync hook. On session start and before any
  `audio-*` skill runs, it compares your installed skills kit
  (`~/.claude/skills/audioscape-quickstart/KIT_VERSION`) against the server
  and syncs automatically. Skills are never allowed to run stale.

## Kit sync details

- Previous skill versions are kept as `*.bak` next to the live directories in
  `~/.claude/skills/`.
- `touch ~/.audioscape/kit-pin` pins your kit (disables sync); delete the
  file to re-enable. Pinned kits are unsupported.
- Remote checks are throttled to one per 5 minutes and fail open on network
  trouble.

## Resetting (early-access testers)

`/audioscape:reset` returns this machine to a brand-new-user state: revokes
the sign-in server-side, deletes `~/.audioscape` and the installed skills
(with their `*.bak` backups). Restart Claude Code afterwards and the skills
reinstall automatically; `/audioscape:login` signs you back in.

## Revoking access

Delete `~/.audioscape/token.env` locally, and revoke the `MCP - AudioScape
Claude Code Plugin` key on
[developer.audioscape.ai/keys](https://developer.audioscape.ai/keys).
