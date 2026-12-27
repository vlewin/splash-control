.PHONY: help quick build app check test lint fmt verify scan scan-rules pre-pr run screenshot test-bench reload-ui snap-view ax-check ui-test ui-fake-test ui-vm-test ui-vm-switch release-local

help: ## show targets
	@grep -E '^[a-z]+:.*##' $(MAKEFILE_LIST) | awk -F':.*## ' '{printf "  %-12s %s\n", $$1, $$2}'

# One toolchain for build, test and app: Homebrew when installed, otherwise the
# Command Line Tools'. Everything below runs on whichever this resolves to, so a
# green `make verify` exercises the same compiler that assembles dist/Splash.app.
SWIFT_TOOLCHAIN ?= $(if $(wildcard /opt/homebrew/opt/swift/bin/swift),/opt/homebrew/opt/swift)
export PATH := $(if $(SWIFT_TOOLCHAIN),$(SWIFT_TOOLCHAIN)/bin:)$(PATH)

# The Testing macro plugin sits in different places per toolchain: CLT buries
# libTestingMacros.dylib under lib/swift/host/plugins/testing, a directory the
# macro loader does not scan; Homebrew installs it where the loader looks. Pick
# the flag from the chosen compiler instead of hardwiring xcrun.
SWIFT_BIN := $(if $(SWIFT_TOOLCHAIN),$(SWIFT_TOOLCHAIN)/bin/swift,$(shell xcrun --find swift))
SWIFT_PREFIX := $(patsubst %bin/swift,%,$(SWIFT_BIN))
# Homebrew Swift 6.4 nests the plugins inside its xctoolchain.
TESTING_PLUGINS := $(firstword $(wildcard $(SWIFT_PREFIX)lib/swift/host/plugins/testing $(SWIFT_PREFIX)Swift-*.xctoolchain/usr/lib/swift/host/plugins/testing))
TESTING_PLUGIN_FLAGS := $(if $(wildcard $(TESTING_PLUGINS)),-Xswiftc -plugin-path -Xswiftc $(TESTING_PLUGINS))

# Default to installed release SDK when CLT SDK is mismatched with Swift compiler
SDKROOT ?= $(shell [ -d /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk ] && echo /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk || xcrun --show-sdk-path)
export SDKROOT

build: ## compile inner loop
	swift build

app: ## assemble dist/Splash.app
	bash Scripts/make-app.sh

check: ## script suites (core + agent-status + release-local guards)
	$(TEST_ENV) bash Scripts/check_core.sh && $(TEST_ENV) bash Scripts/check_agent_status.sh && $(TEST_ENV) bash Scripts/check_release_local.sh

test: ## swift-testing suite
	$(TEST_ENV) swift test $(TESTING_PLUGIN_FLAGS)

# Tests never touch the user's logs, config or server (Scripts: no spawn).
TEST_ENV := SPLASH_CONTROL_LOG_DIR=$(CURDIR)/.build/test-logs SPLASH_CONTROL_CONFIG=$(CURDIR)/.build/test-config.json SPLASH_CONTROL_NO_SPAWN=1

FILTER ?= Bench
test-bench: ## agent inner loop: matching tests only, failures + summary
	@set -o pipefail; $(TEST_ENV) swift test $(TESTING_PLUGIN_FLAGS) --filter '$(FILTER)' 2>&1 | grep -E '✘|error:|Test run with'

quick: ## inner loop per edit: build + TESTS= suite + lint changed files (verify once at the end)
	@$(TEST_ENV) TESTING_PLUGIN_FLAGS='$(TESTING_PLUGIN_FLAGS)' TESTS='$(TESTS)' bash Scripts/quick.sh

lint: ## formatter gate, zero warnings (strict)
	xcrun swift-format lint --strict --recursive Sources

fmt: ## rewrite Swift sources with the formatter (same rules make lint checks)
	xcrun swift-format format --in-place --recursive Sources

verify: ## all hard gates: check + test + lint, every one green
	bash Scripts/verify.sh

scan: ## security scan: semgrep + qlty + shellcheck + gitleaks, mandatory before opening a PR
	bash Scripts/scan.sh

scan-rules: ## show semgrep-rules changes since the pinned commit (to move the pin)
	bash Scripts/scan.sh --refresh

pre-pr: ## everything a PR needs: fmt, then verify, then scan
	make fmt && make verify && make scan

run: app ## quit, rebuild, relaunch from dist, show process path
	defaults write com.vlewin.splash-control SPLASH_SKIP_QUIT_CONFIRM -bool true 2>/dev/null; \
	osascript -e 'quit app "Splash"' 2>/dev/null; sleep 2; \
	defaults delete com.vlewin.splash-control SPLASH_SKIP_QUIT_CONFIRM 2>/dev/null; \
	open dist/Splash.app && sleep 2 && ps -Ao pid,command | grep "[S]plashControl"

reload-ui:
	@bash Scripts/reload-ui.sh

VIEW ?= live
THEME ?=
screenshot: ## capture tab (VIEW=settings, default: live; SUB=/CARD=/STATE= optional; THEME=light|dark pins the capture theme)
	./Scripts/screenshot.sh /tmp/shot-$(VIEW).png $(VIEW) "$(SUB)" "$(CARD)" "$(STATE)" "$(THEME)"

# Exception only: a Release run that was assigned no macOS runner. The script
# refuses on anything else; CONFIRM=<tag> is what makes it publish.
release-local: ## exception: publish locally when the release run got no macOS runner (CONFIRM=<tag>)
	CONFIRM="$(CONFIRM)" bash Scripts/release-local.sh

ax-check: ## prove System Events may drive the app (0 ok · 2 denied · 3 not running)
	./Scripts/ax-check.sh

# Read-only UI assertions against the running app (Tests/UI). Deliberately not
# part of check/verify/quick/pre-pr: it needs the app open, Accessibility
# granted, and the splash server up. switch-model.sh is left out: its menus grab
# the user's mouse and keyboard, and it can restart the server.
ui-test: ## run the read-only UI flows (verify-verdict; needs peekaboo + jq + timeout)
	@for t in peekaboo jq timeout; do \
	  command -v "$$t" >/dev/null 2>&1 || { echo "missing $$t: run brew bundle" >&2; exit 2; }; \
	done
	bash Tests/UI/verify-verdict.sh

ui-fake-test: ## test the fake splash CLI and local HTTP status server
	bash Tests/UI/fake-splash-test.sh

ui-vm-test: app ## click through model switch, stop, start, crash and quit in a throwaway macOS VM (needs tart)
	bash Tests/UI/vm.sh

ui-vm-switch: app ## the switch flow and the Ask toolbar click in that VM: the gate for a card that changes the window, the toolbar or a dialog
	UI_VM_SCRIPTS="switch-model ask-button" bash Tests/UI/vm.sh

snap-view: ## offscreen render of one view case (SNAP=select-widths)
	./dist/Splash.app/Contents/MacOS/SplashControl --snap $(SNAP) --out /tmp/snap-$(SNAP).png $(if $(DARK),--dark,)
