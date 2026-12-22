# Developer tools, installed with `brew bundle`. None of them ships in the app,
# which has no external dependencies. macOS already provides jq.

# `make scan`
brew "semgrep"
brew "qltysh/tap/qlty"
brew "gitleaks"
brew "shellcheck"

# `timeout`, used by Scripts/reload-ui.sh and Tests/UI
brew "coreutils"

# Optional, Tests/UI only: clicks the running app through Accessibility
tap "openclaw/tap"
brew "openclaw/tap/peekaboo"

# Optional, `make ui-vm-test` only: runs the UI flow in a throwaway macOS VM
tap "openai/tools"
brew "openai/tools/tart"
