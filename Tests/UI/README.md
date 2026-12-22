# UI tests

Shell tests that click the running app by name through macOS Accessibility,
using [Peekaboo](https://github.com/openclaw/Peekaboo) (`brew bundle`). Optional:
no build, gate or release needs them.

| Test | What it does | Disturbs the user |
|---|---|---|
| `make ui-test` (`verify-verdict.sh`) | Changes tabs, reads the Memory verdict | Tabs change in the open window |
| `switch-model.sh --to "<title>" --dry-run` | Picks a model and picks the old one again | Yes: an open menu grabs mouse and keyboard |
| `switch-model.sh --to "<title>" --allow-server-restart` | The same with two real server restarts, then restores the model | Yes, and the server is gone meanwhile |

Rules

- Ask the user before any run on a Mac they are using. Never start a test that
  opens a menu or dialog unasked.
- `--allow-server-restart` waits until the server is idle. Idle does not prove
  that no agent depends on it: ask first.
- The app window must be open; behind other windows is fine.
- `switch-model.sh` saves the picked model at once. After an aborted run, check
  that Settings shows the original model.
- Keep a test here only if it covers a central feature or a bug that really
  happened. One-off checks source `helpers.sh` from outside the repo.
- Click by visible name or identifier. No coordinates, no pixel parsing.
