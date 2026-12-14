# Privacy and network access

Shrew reads locally available system, hardware, process and network statistics under your account. Network traffic rates come from local counters. The app list on the Network page uses local TCP socket information for processes your account can inspect. Disk Map reads directory entries and file metadata for the folder you select. Settings and reading history stay on your machine.

- Settings are stored under `$XDG_CONFIG_HOME/jc372/` (usually `~/.config/jc372/`).
- Saved history is in `$XDG_STATE_HOME/shrew/history.json` (usually `~/.local/state/shrew/history.json`). Live state uses `$XDG_RUNTIME_DIR/shrew/` when available.
- Builds with the sidebar release indicator request GitHub’s public latest-release endpoint once when the dashboard opens. GitHub receives the connection IP address and a user agent identifying the Shrew version. The request carries no readings, files or logs. Clicking the update version opens GitHub Releases in your browser.
- A ping runs only when you start it. The selected target can be your local router, Cloudflare (`1.1.1.1`) or Google (`8.8.8.8`).
- Shrew has no telemetry or account requirement. Issue reports and screenshots are shared only when you choose to post them.
