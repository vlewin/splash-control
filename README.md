# Splash Control (SplashControl)

Native macOS menu-bar controller and real-time telemetry dashboard for the [Splash](https://github.com/incoai/splash) LLM inference engine.

<p align="center">
  <img src="Resources/AppIcon.png" width="128" alt="Splash Control Icon" />
</p>

<p align="center">
  <strong>High-throughput local LLM monitoring, process management, and visual diagnostics for Apple Silicon.</strong>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/Platform-macOS%2026.4%2B%20(M3%2B)-blue?style=flat-square" alt="macOS 26.4+ (Apple M3+)" />
  <img src="https://img.shields.io/badge/Swift-5.10%2B-orange?style=flat-square" alt="Swift 5.10+" />
  <img src="https://img.shields.io/badge/Dependencies-Zero%20External%20SPM-green?style=flat-square" alt="Zero Dependencies" />
  <img src="https://img.shields.io/badge/Inference-IncoAI%20Splash-purple?style=flat-square" alt="Splash LLM Runtime" />
  <a href="https://github.com/vlewin/splash-control/releases/latest"><img src="https://img.shields.io/github/v/release/vlewin/splash-control?style=flat-square&label=release" alt="Latest release" /></a>
  <a href="https://github.com/vlewin/splash-control/actions/workflows/pull-request.yml"><img src="https://img.shields.io/github/actions/workflow/status/vlewin/splash-control/pull-request.yml?style=flat-square&label=ci" alt="CI status" /></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-Apache--2.0-blue?style=flat-square" alt="Apache-2.0 license" /></a>
</p>

---

## Overview

**Splash Control** is a lightweight macOS menu-bar companion for [IncoAI's Splash](https://github.com/incoai/splash) runtime. It manages the local `splash serve` engine (on `127.0.0.1:8000` by default; the port and bind scope are configurable), watches engine state via `/status`, switches models in one click, and shows a 7-tab telemetry dashboard.

Built with SwiftUI, AppKit, and Apple Charts. No external packages.

---

## The Dashboard

<p align="center">
  <img src="screenshots/live.png" alt="Live tab: decode rate, prefill, memory, and cache hit rate hero tiles above a full sub-tile grid" />
</p>

---

## Key Features

### 🟢 Dual-Axis Status Indicator

The menu-bar item is a status light **and** a control surface:

- **Service State**: Clean indicators for server status (`up`, `starting`, `restarting`, `down`, `failed`).
- **Inference Phase**: Dynamic feedback distinguishing prefill/loading (`⚪️ blinking`), active token decoding (`🟢 blinking`), idle ready state (`⚪️ solid`), and engine pressure (`🟠 memory-capped / pressure`).
- **Real-Time Ticker**: Displays live generation rates (e.g. `24.5 tok/s`) directly in the macOS menu bar.

<p align="center">
  <img src="screenshots/tray.png" width="55%" alt="The menu: status dot, live decode rate, engine status, model switch, start/stop/restart, and copy endpoint / curl" />
</p>

### 🚀 Zero-Friction Process Management

- **Automatic Binary Resolution**: Finds the `splash` executable automatically across Apple Silicon (`/opt/homebrew/bin/splash`), Intel (`/usr/local/bin/splash`), `PATH`, or custom overrides.
- **Graceful Lifecycle**: Managed start, stop, SIGTERM escalation, port collision detection, and seamless adoption of externally started server processes.

### 📊 7-Tab Telemetry Dashboard

The dashboard window dynamically adjusts its height per tab to fit its components without awkward blank space.

<div style="display: flex; gap: 16px; flex-wrap: wrap;">
  <div style="flex: 1 1 46%; min-width: 300px;">
    <img src="screenshots/metrics.png" width="100%" alt="Metrics tab: decode throughput, TTFT, memory, and KV pages charts" />
    <p align="center"><em>Four rolling series on a 15/30/60-min window. Drag any chart and all four scrub in sync.</em></p>
  </div>
  <div style="flex: 1 1 46%; min-width: 300px;">
    <img src="screenshots/settings.png" width="100%" alt="Settings tab: server configuration" />
    <p align="center"><em>Every control maps to a real <code>splash serve</code> flag.</em></p>
  </div>
</div>

<p align="center">
  <img src="screenshots/info.png" width="70%" alt="Info tab: about panel, runtime environment, and credits" />
  <br />
  <em>Engine version, power mode, installed models, config location, and project links.</em>
</p>

<p align="center"><em>Live, Statistics (with a built-in benchmark), and Logs are in the app too. Try it.</em></p>

### 🏁 Benchmarks
Statistics → Benchmark runs a fixed scenario set (instruction, reasoning, code, long context, vision) against each selected model. It starts from the model's Baseline, plus variants that change only the knobs the model supports (ANE, loop adapter, KV format).

<img src="screenshots/benchmark.png" width="100%" alt="Benchmark tab: comparison bars and per-scenario breakdown for two models" />
<p align="center"><em>Mean decode, TTFT, memory and load time side by side, with every scenario underneath.</em></p>

Statistics → Coding runs Harbor's Terminal-Bench tasks against the serving model. Three details the run needs:

- **Endpoint**: terminus-2's model client runs in Harbor's process on the Mac, so it uses `http://127.0.0.1:<port>/v1` (the configured port). Agents that run *inside* the task container need `http://host.docker.internal:<port>/v1` instead.
- **API key**: Harbor has no `--api-key` flag; the key goes in the environment variable named by `--api-key-name` (`OPENAI_API_KEY` here).
- **Jobs directory**: each run writes `<jobs dir>/<job name>/result.json`; the default is `~/Library/Application Support/SplashControl/harbor-jobs`.

---

## Architectural Philosophy

- **Zero External Dependencies**: `Package.swift` contains zero external packages. Everything is built using macOS standard libraries (SwiftUI, AppKit, Combine, Charts, ServiceManagement).
- **Native Efficiency**: Negligible CPU footprint while idling; single HTTP status probe per interval with connection reuse.
- **Strict Layout Safety**: Built according to strict structural layout guidelines (three-column wing centering, non-wrapping numeric baselines, resilient frame constraints).
- **Privacy by Design**: All telemetry and logs remain 100% local on your machine. File paths displayed in the UI use standard tilde notation (`~/Library/Logs/...`) to protect user identity in shared screenshots.

---

## Requirements

- **Operating System**: macOS 26.4 or later on Apple M3+ (matches the Splash runtime's own floor).
- **Inference Runtime**: [Splash LLM Server](https://github.com/incoai/splash) installed via Homebrew:
  ```bash
  brew tap incoai/tap
  brew install splash
  ```

---

## Building & Installation

### Option 1: Homebrew Cask

Once the `vlewin/tap` repository exists (see `Scripts/render-cask.sh` — it is
rendered and published by the release pipeline on every tagged release):

```bash
brew trust vlewin/tap                      # Homebrew needs the tap trusted first
brew install --cask vlewin/tap/splash-control
```

The cask pulls the splash engine from `incoai/tap` automatically. Until the
tap is created, use Option 2.

### Option 2: Build the Standalone App Bundle

To assemble and ad-hoc sign `dist/Splash.app`:

```bash
# Clone the repository
git clone https://github.com/vlewin/splash-control.git
cd splash-control

# Assemble Splash.app
make app

# Launch the app
open dist/Splash.app
```

You can move `dist/Splash.app` to your `/Applications` directory.

#### First launch: Gatekeeper

The bundle is ad-hoc signed and **not notarized**, so macOS Gatekeeper blocks
the first open with a "can't be opened because the developer cannot be verified"
warning. Dismiss it once, either:

- **Control-click (or right-click) `Splash.app` → Open → Open** in the dialog, or
- **System Settings → Privacy & Security** → find the blocked entry → **Open Anyway**.

This is a one-time action. From then on the app opens normally from wherever you
keep it.

### Option 3: Swift Package Manager (Development)

```bash
# Compile debug build
make build

# Run directly
swift run SplashControl
```

### Running Test Suites

Verify core metrics, formatters, and status derivation logic:

```bash
make check
```

---

## Client Integration

Splash Control serves an OpenAI-compatible API on `http://127.0.0.1:8000/v1` by default (the port and bind scope are configurable)
for coding assistants and local LLM clients. One concept explains every
setup failure: **the server accepts a single model id, the one it loaded,
and nothing else.** A request naming anything else fails with
`model_not_found`, and switching models in the tray invalidates every client
config holding the old id.

Find the current id in the Live tab header, or ask the server:

```bash
curl http://127.0.0.1:8000/v1/models
```

### cURL Quick Test

The Live view has a `curl` button that copies a working request with the
right id already filled in. By hand it looks like this:

```bash
curl http://127.0.0.1:8000/v1/chat/completions \
  -H "Content-Type: application/json" \
  -d '{
    "model": "incoai/Qwen3.8-27B-Splash",
    "messages": [{"role": "user", "content": "Hello Splash!"}]
  }'
```
Replace the id with the one your server reports. Simplest of all for scripts:
omit `model` entirely — with a single model loaded, the server uses it
(verified against the live server).

### Pi Agent / OpenCode / Cline Configuration

These harnesses require a model name in their settings, so omission is not
an option:

- **Base URL**: `http://127.0.0.1:8000/v1`
- **API Key**: Any dummy string (e.g. `splash-local`) or configured key.
- **Model Name**: `default` — the stable alias the tray serves by default.
  It keeps working across model switches; change or clear it in
  Settings → Advanced.

### MCP endpoint for agents

Splash Control listens for MCP (Model Context Protocol) requests on
`http://127.0.0.1:9001/mcp`. The listener is loopback-only and **off by
default**; turn it on with *Settings → App → “Let agents use Splash
Control”*. Three tools are served: `status` (serving model, ready flag,
state), `list_models` (the model ids installed on this machine) and
`load_model` (ask the tray to switch to an installed model). A
`load_model` the gate allows does not change anything by itself: the
switch runs as its own step, the Live tab shows a banner while it runs,
and the ready banner can undo it once, back to the model that served
before.

---

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) for how to contribute. Report security issues privately as described in [SECURITY.md](SECURITY.md), and follow the [Code of Conduct](CODE_OF_CONDUCT.md).

---

## Credits & Acknowledgements

- **[IncoAI](https://github.com/incoai)** for creating and open-sourcing the high-performance [Splash LLM Runtime](https://github.com/incoai/splash).
- Built with ❤️ for the local AI engineering community on macOS.

---

## License

Copyright 2026 Vlad Lewin.

Licensed under the Apache License, Version 2.0. See [LICENSE](LICENSE) and [NOTICE](NOTICE).
Splash, the engine this app connects to, is a separate project by IncoAI, also under Apache-2.0.
