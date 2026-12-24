# UI tests

Shell tests that find the running app's controls by accessibility identifier
and click them through macOS Accessibility,
using [Peekaboo](https://github.com/openclaw/Peekaboo) (`brew bundle`). Optional:
no build, gate or release needs them.

| Test | What it does | Disturbs the user |
|---|---|---|
| `make ui-test` (`verify-verdict.sh`) | Changes tabs, reads the Memory verdict | Tabs change in the open window |
| `switch-model.sh --to "<title>" --dry-run` | Picks a model and picks the old one again | Yes: an open menu grabs mouse and keyboard |
| `switch-model.sh --to "<title>" --allow-server-restart` | The same with two real server restarts, then restores the model | Yes, and the server is gone meanwhile |
| `make ui-fake-test` | Exercises `Tests/UI/fake/splash` on a random loopback port | No; it starts and stops only its own fake process |
| `make ui-vm-test` | Builds the app and runs `switch-model.sh` (both restarts) and `lifecycle.sh` (Stop, Start, a stop while the server keeps answering, crash with automatic recovery and its limit dialog, a restarted server that ends before it is ready, failed start, both quit choices, taking over a running server and recovering it) in a fresh macOS VM, against `fake/splash` | No; it needs 4 GB of free memory for about three minutes |

`fake/splash` serves the schema 8 status fixture and delays readiness to make
restart flows observable without loading a model. Its file is named
`splash` because the app recognises its server by that name. The isolated test uses a
random port other than 8000 and 9000; it is not part of `make verify`.

`vm.sh` clones a macOS image with [Tart](https://github.com/openai/tart)
(`brew bundle`),
runs `vm-guest.sh` inside and always deletes the clone. The first run downloads
the image, about 40 GB in `~/.tart`. It is the only place where the menus and
dialogs are clicked with a real mouse (`UI_REAL_CLICKS=1`). `UI_VM_IMAGE` and
`UI_VM_MEMORY` (in MB) change the defaults.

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
- Find controls by accessibility identifier (set in Swift: the tab segments
  `main.tab.*` / `settings.tab.*`, `live.start-stop`, `settings.discard`,
  `settings.restart-server`, `settings.model.picker`, `settings.memory.verdict`).
  Menu items and dialog buttons are system elements without identifiers and
  stay looked up by visible text. No coordinates, no pixel parsing.
