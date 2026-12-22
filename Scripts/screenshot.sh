#!/usr/bin/env bash
set -euo pipefail

DEST="${1:-/tmp/splash_dashboard.png}"
TAB="${2:-}"    # optional: 1/live, 2/metrics, 3/stats, 4/logs, 5/clients, 6/settings, 7/info
SUB="${3:-}"    # optional sub-tab title, e.g. Benchmark (Statistics) or Memory (Settings) — persisted @AppStorage
CARD="${4:-}"   # optional: crop to one Settings card() by slug, e.g. memory-concurrency
STATE="${5:-}"  # optional named UI state: lora-menu, model-menu, lora-catalog
THEME="${6:-}"  # optional capture-only theme pin: light|dark (never the user's choice)
FRAMES=/tmp/splash-card-frames.json
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# SUB/STATE navigation drives the app through System Events: prove the
# permission first so a denied grant fails here instead of capturing the
# wrong tab (ax-check: 0 ok · 2 denied · 3 app not running).
if [ -n "$SUB" ] || [ -n "$STATE" ]; then
    "$DIR/ax-check.sh" || exit $?
fi

# With SUB/STATE given, a failed System Events navigation is an error, never
# a silent capture of whatever tab happens to be open.
strict_nav=0
if [ -n "$SUB" ] || [ -n "$STATE" ]; then
    strict_nav=1
fi
nav_strict() {
    if [ "$strict_nav" = 1 ]; then
        echo "screenshot: navigation failed (System Events error) — Accessibility or window layout changed" >&2
        exit 4
    fi
}

# Window ids owned by the app, one per line: a menu or sheet opens as its own
# window, so STATE captures diff this list before/after.
app_window_ids() {
    swift -e '
import CoreGraphics
if let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] {
    for w in list {
        let owner = w[kCGWindowOwnerName as String] as? String ?? ""
        let wid = w[kCGWindowNumber as String] as? Int ?? 0
        if owner.contains("Splash") && wid > 0 { print(wid) }
    }
}
'
}
if [ -n "$SUB" ]; then
    # @AppStorage stores the title-case raw values ("Memory", "CLI", "Model History").
    SUB="$(printf '%s' "$SUB" | awk '{
        s = tolower($0); n = split(s, w, " "); out = ""
        for (i = 1; i <= n; i++)
            out = out (i > 1 ? " " : "") toupper(substr(w[i], 1, 1)) substr(w[i], 2)
        if (out == "Cli") out = "CLI"
        print out
    }')"
    case "$TAB" in
        6|setting*|Setting*) defaults write com.vlewin.splash-control settings_subtab_v2 -string "$SUB" ;;
        *)                   defaults write com.vlewin.splash-control stats_subtab -string "$SUB" ;;
    esac
fi

if [ -n "$CARD" ]; then
    # The app reports card frames only while this default is true (DESIGN.md § 4).
    defaults write com.vlewin.splash-control card_frames_debug -bool true
    rm -f "$FRAMES"
fi

# THEME=light|dark pins the app appearance for this capture only: write the
# debug_theme_override key the app reads at launch, reload the UI so it takes
# effect, and the EXIT trap removes the key and reloads again (also on
# failure) so the user's theme comes back. Without THEME nothing changes.
if [ -n "$THEME" ]; then
    case "$THEME" in
        light|dark) ;;
        *) echo "screenshot: unknown THEME '$THEME' (light, dark)" >&2; exit 4 ;;
    esac
    defaults write com.vlewin.splash-control debug_theme_override -string "$THEME"
    "$DIR/reload-ui.sh" >/dev/null 2>&1 || { echo "screenshot: reload-ui failed for THEME" >&2; exit 4; }
fi

# Normal launches must open on Live: drop the hook keys whatever the capture does.
trap 'defaults delete com.vlewin.splash-control dashboard_tab 2>/dev/null || true
defaults delete com.vlewin.splash-control card_frames_debug 2>/dev/null || true
if [ -n "$THEME" ]; then
    defaults delete com.vlewin.splash-control debug_theme_override 2>/dev/null || true
    "$DIR/reload-ui.sh" >/dev/null 2>&1 || true
fi' EXIT

# 1. Bring SplashControl to front and ensure Dashboard window is open if requested
#
# No scroll-bar manipulation here, deliberately. Setting `value of scroll bar 1
# of scroll area 1 to 0.0` through System Events left the SwiftUI scroll view
# elastic-over-scrolled: the capture came back with ~55 pt of blank window above
# a card whose header was clipped off. Every tab is rebuilt from scratch when
# it is selected (`DashboardView` builds only the selected branch), so a freshly
# switched-to tab is already at the top — the reset could only ever break it.
if [ -n "$TAB" ]; then
    # TAB_IDX = toolbar radio position; TAB_VAL = navigation value the switch
    # in DashboardView reads (segmented `values: [0, 1, 2, 3, 6, 4, 5]`).
    case "$TAB" in
        1|live|Live)         TAB_IDX=1; TAB_VAL=0 ;;
        2|metric*|Metric*)   TAB_IDX=2; TAB_VAL=1 ;;
        3|stat*|Stat*)       TAB_IDX=3; TAB_VAL=2 ;;
        4|log*|Log*)         TAB_IDX=4; TAB_VAL=3 ;;
        5|client*|Client*)   TAB_IDX=5; TAB_VAL=6 ;;
        6|setting*|Setting*) TAB_IDX=6; TAB_VAL=4 ;;
        7|info|Info)         TAB_IDX=7; TAB_VAL=5 ;;
        *) TAB_IDX=1; TAB_VAL=0 ;;
    esac
    # The relaunched UI reads this at launch (DashboardView.initialTab), so it
    # opens on the right tab without a toolbar click.
    defaults write com.vlewin.splash-control dashboard_tab -int "$TAB_VAL"
    if "$DIR/reload-ui.sh" >/dev/null 2>&1; then
        # Fresh instance, no window yet: open the dashboard, nothing else.
        osascript << 'APPLESCRIPT' >/dev/null 2>&1 || nav_strict
tell application "System Events"
    if exists (process "SplashControl") then
        tell process "SplashControl"
            set frontmost to true
            if not (exists window "Splash") then
                set mb to menu bar (count of menu bars)
                click menu item "Open Dashboard" of menu 1 of menu bar item 1 of mb
            end if
        end tell
    end if
end tell
APPLESCRIPT
    else
        # reload-ui failed (Accessibility?): fall back to the toolbar click.
        echo "screenshot: reload-ui failed; falling back to toolbar click" >&2
        defaults delete com.vlewin.splash-control dashboard_tab 2>/dev/null || true
        # Under SUB/STATE the grant is proven (ax-check above); a failed
        # navigation must not degrade into a capture of the wrong tab.
        osascript << APPLESCRIPT >/dev/null 2>&1 || nav_strict
tell application "System Events"
    if exists (process "SplashControl") then
        tell process "SplashControl"
            set frontmost to true
            if not (exists window "Splash") then
                set mb to menu bar (count of menu bars)
                click menu item "Open Dashboard" of menu 1 of menu bar item 1 of mb
            end if
            if exists window "Splash" then
                tell window "Splash"
                    if exists (radio button $TAB_IDX of radio group 1 of group 1 of toolbar 1) then
                        click radio button $TAB_IDX of radio group 1 of group 1 of toolbar 1
                    else if exists (radio button $TAB_IDX of radio group 1 of group 1) then
                        click radio button $TAB_IDX of radio group 1 of group 1
                    else
                        error "toolbar radio button $TAB_IDX not found"
                    end if
                end tell
            end if
        end tell
    end if
end tell
APPLESCRIPT
    fi
    # The window now animates its height over 0.22 s on every tab switch, and
    # `screencapture` fires well inside that. Without this settle the capture
    # lands mid-animation and the PNG shows a height no tab is configured for.
    # 1.5 s also lets the async preflight probe (~1 s) paint green instead of
    # capturing the coding setup card with every indicator still red.
    sleep 1.5
fi

# 1b. Named UI states (STATE=): open by element name/role only, never
# coordinates. A menu or sheet renders in its own window, so capture that new
# window (diffed from the list before opening), then Escape back out. Escape
# closes the menus; the catalog sheet has no cancel action, so the name-based
# Close button is the fallback.
if [ -n "$STATE" ]; then
    before=$(app_window_ids)
    case "$STATE" in
        lora-menu|model-menu)
            if [ "$STATE" = model-menu ]; then
                STATE_LABEL="Model"
            else
                STATE_LABEL="LoRA Adapter"
            fi
            osascript << APPLESCRIPT >/dev/null 2>&1 || { echo "screenshot: STATE '$STATE' — the '$STATE_LABEL' pop-up was not found (System Events)" >&2; exit 4; }
on flatten(el, lst)
    tell application "System Events"
        repeat with c in (UI elements of el)
            set end of lst to c
            set lst to my flatten(c, lst)
        end repeat
    end tell
    return lst
end flatten

tell application "System Events"
    tell process "SplashControl"
        set frontmost to true
        if not (exists window "Splash") then error "no Splash window"
        set flat to my flatten(window "Splash", {})
        set labelIdx to 0
        repeat with i from 1 to count of flat
            set e to item i of flat
            set v to ""
            try
                set v to (value of e) as text
            end try
            if (role of e is "AXStaticText") and (v is "$STATE_LABEL") then
                set labelIdx to i
                exit repeat
            end if
        end repeat
        if labelIdx is 0 then error "label '$STATE_LABEL' not found"
        -- First pop-up/menu button in document order after the label is the row's SelectField.
        repeat with i from (labelIdx + 1) to (count of flat)
            set e to item i of flat
            if role of e is "AXMenuButton" or role of e is "AXPopUpButton" then
                click e
                return
            end if
        end repeat
        error "no pop-up button after '$STATE_LABEL'"
    end tell
end tell
APPLESCRIPT
            ;;
        lora-catalog)
            osascript << 'APPLESCRIPT' >/dev/null 2>&1 || { echo "screenshot: STATE 'lora-catalog' — the 'Harness adapters…' link was not found (System Events)" >&2; exit 4; }
on flatten(el, lst)
    tell application "System Events"
        repeat with c in (UI elements of el)
            set end of lst to c
            set lst to my flatten(c, lst)
        end repeat
    end tell
    return lst
end flatten

tell application "System Events"
    tell process "SplashControl"
        set frontmost to true
        if not (exists window "Splash") then error "no Splash window"
        set flat to my flatten(window "Splash", {})
        repeat with e in flat
            set d to ""
            try
                set d to (description of e) as text
            end try
            if (role of e is "AXLink") and (d contains "Harness adapters") then
                click e
                return
            end if
        end repeat
        error "'Harness adapters…' link not found"
    end tell
end tell
APPLESCRIPT
            # The link is a SwiftUI markdown link: its AXLink exposes no
            # Accessibility action, so the click may silently do nothing.
            sleep 0.6
            sheet_open=$(osascript -e 'tell application "System Events" to tell process "SplashControl" to return (exists sheet 1 of window "Splash") as text' || true)
            if [ "$sheet_open" != true ]; then
                echo "screenshot: STATE 'lora-catalog' — clicked the 'Harness adapters…' link but the sheet did not open (the link exposes no Accessibility action)" >&2
                exit 4
            fi
            ;;
        *)
            echo "screenshot: unknown STATE '$STATE' (lora-menu, model-menu, lora-catalog)" >&2
            exit 4
            ;;
    esac
    sleep 0.6
    after=$(app_window_ids)
    NEW=$(comm -13 <(printf '%s\n' "$before" | sort) <(printf '%s\n' "$after" | sort) | head -1)
    if [ -z "$NEW" ]; then
        echo "screenshot: STATE '$STATE' opened no new window" >&2
        exit 4
    fi
    screencapture -l "$NEW" -o "$DEST"
    osascript -e 'tell application "System Events" to key code 53' >/dev/null 2>&1 || true
    osascript -e 'tell application "System Events" to tell process "SplashControl"' \
        -e 'if exists (sheet 1 of window "Splash") then click button "Close" of sheet 1 of window "Splash"' \
        -e 'end tell' >/dev/null 2>&1 || true
    echo "Captured Splash $STATE (window ID $NEW) to $DEST"
    exit 0
fi

# 2. Get Window ID
if [ ! -x "$DIR/find-window-id" ] && [ -f "$DIR/find-window-id.swift" ]; then
    swiftc -O "$DIR/find-window-id.swift" -o "$DIR/find-window-id" 2>/dev/null || true
fi
if [ -x "$DIR/find-window-id" ]; then
    WID="$("$DIR/find-window-id" "Splash Control" Splash 2>/dev/null || "$DIR/find-window-id" Splash Splash 2>/dev/null || true)"
fi
if [ -z "${WID:-}" ]; then
    WID=$(swift -e '
import CoreGraphics
if let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] {
    for w in list {
        let owner = w[kCGWindowOwnerName as String] as? String ?? ""
        let name = w[kCGWindowName as String] as? String ?? ""
        let wid = w[kCGWindowNumber as String] as? Int ?? 0
        if (owner == "Splash Control" || owner == "Splash" || owner == "SplashControl") && (name == "Splash" || name == "Splash Control") {
            print(wid)
            break
        }
    }
}
')
fi

if [ -z "$WID" ]; then
    echo "Error: Splash dashboard window not found" >&2
    exit 1
fi

# 3. Capture cleanly
screencapture -l "$WID" -o "$DEST"
echo "Captured Splash window (ID $WID) to $DEST"

# 4. Optional crop to one card, from the frames the app reported itself.
if [ -n "$CARD" ]; then
    python3 -I - "$FRAMES" "$CARD" "$DEST" <<'PY'
import json, struct, subprocess, sys

frames_path, card, dest = sys.argv[1:4]
try:
    data = json.load(open(frames_path))
except (OSError, ValueError):
    sys.exit(f"screenshot: no card frames reported at {frames_path}")
if card not in data:
    valid = ", ".join(sorted(k for k in data if not k.startswith("_")))
    print(f"screenshot: unknown CARD '{card}'; valid: {valid}", file=sys.stderr)
    sys.exit(2)
x, y, w, h = data[card]
scale = data["_scale"][0]
with open(dest, "rb") as f:
    head = f.read(24)
png_w, png_h = struct.unpack(">II", head[16:24])
# Frames already carry the title-bar offset (window coordinates), so they map
# straight to capture pixels.
cy, cx = max(0, round(y * scale)), max(0, round(x * scale))
ch = min(max(1, round(h * scale)), png_h - cy)
cw = min(max(1, round(w * scale)), png_w - cx)
tmp = dest + ".crop.png"
subprocess.run(
    ["sips", "--cropOffset", str(cy), str(cx), "--cropToHeightWidth", str(ch), str(cw),
     dest, "--out", tmp], check=True, capture_output=True)
subprocess.run(["mv", tmp, dest], check=True)
PY
fi
