---
description: Sign in to AudioScape (short code, approved in your browser)
---

Sign the user in to AudioScape using the plugin's device-flow script. Follow
these steps exactly:

1. Run the script with the Bash tool **in the background** (it waits up to 15
   minutes for browser approval):
   `sh "${CLAUDE_PLUGIN_ROOT}/scripts/login.sh"`
2. Read its early output and show the user the two things it printed: the URL
   (`https://developer.audioscape.ai/activate`) and the 8-character code. Tell
   them to open the URL in their browser, sign in with Roblox if asked, and
   enter the code.
3. Wait for the background script to finish. On success it writes the token
   file and prints confirmation — relay that, then retry whatever AudioScape
   call needed auth. On failure, relay the script's error message.

Rules:
- Never open the URL for the user via shell commands (`open`, `xdg-open`,
  etc.), and never construct or open any other OAuth URL — the short URL and
  code shown to the user are the entire flow.
- Never ask the user to paste tokens, codes from the browser, or any secret
  into the chat.
