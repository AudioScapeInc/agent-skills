---
description: Reset AudioScape to a brand-new-user state (revoke grant, wipe skills + tokens)
---

Reset all AudioScape state on this machine so the user can start over as if
they had never onboarded — used by early-access testers to re-run onboarding
from scratch.

1. Unless the user already explicitly asked for a reset, confirm once: this
   revokes their AudioScape sign-in, deletes `~/.audioscape`, and deletes the
   installed AudioScape skills (including backups). The plugin itself stays
   installed.
2. Run `sh "${CLAUDE_PLUGIN_ROOT}/scripts/reset.sh"` with the Bash tool and
   relay its output.
3. Tell the user to restart Claude Code — the skills reinstall automatically
   at the next session start, and `/audioscape:login` signs them back in.
4. From this point on, treat the user as brand new to AudioScape: no
   assumptions from earlier onboarding, interviews, or setup state.
