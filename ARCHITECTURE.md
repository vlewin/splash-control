# ARCHITECTURE.md

Technical architecture, runtime contract, and system integration for Splash Control (`SplashControl`).

---

## 1. System boundary & Architecture overview

Splash Control is a macOS menu-bar app (SwiftUI + AppKit) that starts, monitors, and controls a running `splash` LLM server. It resolves the `splash` binary (config override → `/opt/homebrew/bin/splash` → `/usr/local/bin/splash` → `PATH`), spawns `splash serve`, polls `GET /status` on the configured port (default `127.0.0.1:8000`), and renders seven tabs:
**Live, Metrics, Statistics, Logs, Clients, Settings, Info** (benchmark UI lives inside Statistics).

A `splash` server already listening on the configured port is adopted as the managed server, and its flags become the app's config (§ 5).

There is **no backend of our own.** The splash server is the system under observation; this app only reads it. The runtime lives in a separate repository (`incoai/splash`).

---

## 2. Locked stack & Invariants

- **Language**: Swift, `swift-tools-version:5.10`, a `SplashControl` executable target, a small `SplashControlKit` DTO library (`StatusDTO`, `SplashClient` — kept as a library so the tests stay cross-platform; SPM 5.5+ allows test targets to depend on executable targets), a `SplashControlKitTests` target, and a macOS-gated `SplashControlTests` target for the app's logic.
- **Platform floor**: `Package.swift` declares `.macOS("26.4")`, mirroring the runtime's floor (splash 1.2.x requires **Apple M3+ / macOS 26.4+**). `Resources/Info.plist`'s `LSMinimumSystemVersion` must match.
- **UI**: SwiftUI + AppKit menu-bar integration (`TrayController`).
- **Zero external SPM dependencies**: `Package.swift` has none and none get added.
- **Build**: `make build` (inner loop) · `make app` (assembles `dist/Splash.app`, ad-hoc signed) · `make check` (both assertion suites). Targets delegate to `Scripts/`; the Makefile holds no logic.
- `StatusDTO` is a **mirror of the server schema**, not our domain model. Conversions into display models happen in `StatsModel`/views.
- Dynamic auto-fit content height: tabs report inner height via `ContentHeightKey`, clamped to minimum 380pt.
- **Subprocess isolation from the render path (BUG-17):** never run synchronous subprocesses (`Process.waitUntilExit()` via `runTool`, e.g. `lsof`/`netstat`) inside a SwiftUI view body, helper, or computed getter — `waitUntilExit()` pumps the runloop and re-enters SwiftUI rendering (fatal `EXC_BAD_ACCESS`). Probe results live in `@Published` properties refreshed asynchronously by the poll loop.
- **Chart and render-loop performance (BUG-18 / CPU guard):** never evaluate O(N) bucketing (`chartPoints`), point filtering (`visiblePoints`), or dynamic geometry (`barWidth`, `plotDomain`, `barPadding`) inside chart mark closures (`ForEach`) or per-mark accessors. Hoist all visible points, bar dimensions, and domain bounds once before the `Chart` builder. For bar charts, `barPadding` is strictly `bucketDuration` and `barWidth` is computed directly from `xDomain` without re-walking data points.

---

## 3. The menu-bar dot state machine

The dot has **two independent axes**. Conflating them is the most common regression:
- **Service**: `down · starting · restarting · up · failed`
- **Agent**: `decoding · loading · idle · queued · …`

`StatsModel.trayLook(service:agent:) -> TrayLook` is the **only** place the two meet. `TrayController` calls it from `updateIcon`, `redrawDot`, and `updateTitle` alike. Never re-derive the state anywhere else.

**Service state wins only when the service is unhealthy.** When it is up, the agent decides the colour — and `up` with *no snapshot yet* is **grey ("don't know yet")**, never an empty ring. An empty ring means exactly one thing: no server.

| state | dot | meaning |
|---|---|---|
| prefill running, nothing decoded yet | ⚪️ **white, blinking** | waiting for a first token |
| `decoding` | 🟢 **green, blinking** | producing |
| `idle` | ⚪️ grey, solid | up, healthy, nothing to do |
| `queued` · `suspended` · `draining` · `recovering` · `stale` · `budgetCapped` · `memoryPressure` | 🟠 orange | needs attention |
| `error` | 🔴 red | failed |
| `starting` / `restarting` | 🟣 purple | a restart, **not** engine pressure |
| no server | **empty ring** | nothing asserts a server is there |

- Dot **size** is the primary ok-vs-warn separator (0.34 / 0.36 / 0.46 / 0.50), not hue.
- `budgetCapped` / `memoryPressure` outrank the agent phase: a green dot must never hide an active memory warning.
- Idle weight release: since 1.2.0 the engine frees weights 10 minutes after the last request and restores on the next. `weights.released` (1.2.1+) is authoritative.

---

## 4. The splash runtime contract

Everything here was traced in the `incoai/splash` source and probed against live servers.

### 4.1 Version pinning
The installed runtime is the Homebrew stable release `incoai/tap/splash` (`/opt/homebrew/bin/splash` → Cellar).
- Check installed release: `splash --version`.
- Live server serves **`schema_version 9`** (splash 1.9.2; 1.6.0–1.9.1 served 8, 1.2.0–1.5.0 served 6).
- Schema 6 renames/deletions:
  - `kv.resident_backing_bytes` → `kv.allocated_bytes` (conservative floor)
  - `latency.ttft` → `latency.http_ttft` (`splash_http_ttft_seconds` in `/metrics`)
  - New section in 1.2.1: `weights` (`idle_release_seconds`, `released`, `restores`).
- `StatusDTO` must stay an **all-optional subset**: keys a release predates stay optional.
- Supported splash range (tested-against, shown in the Info tab): **1.2.0 – 1.9.2**. Keep in sync with `InfoView.supportedSplash`. 1.4.1's and 1.5.0's `/status` are still schema 6 (11 is 1.4.1's native wire protocol, which this app never speaks); 1.6.0 raises it to 8.
- 1.3.0 adds `ane_ffn` (the Neural Engine prefill-FFN split; 8 keys, all optional in the DTO). `admission.held_behind_refusal`/`restoring` are schema-6 keys (on the wire since 1.2.0) the DTO never mirrored until now; they are admission's own marks, not sub-counters of `waiting`.
- 1.3.1 adds `thermal_state` at root `/status` (macOS thermal throttling status: nominal/fair/serious/critical), `weights.restore_failures` (memory restore failures/timeouts after idle release), and `state.idle_context_windows`. Legacy Splash packages (`incoai/Qwen3.8-27B-Splash`) are deprecated upstream in favor of MLX targets (`mlx-community/Qwen3.8-27B-4bit`).
- 1.3.2 adds `active_requests` (live in-flight request array with prompt/generation progress and phase), `weights.restoring` (boolean indicating active weight restoration into memory), `memory_plan.model.state_format` (`fp32` | `bf16`), governor host spare telemetry (`host_spare_bytes`, `host_spare_reserve_bytes`), dynamic disk limit/gating (`limit_bytes`, `volume_available_bytes`, `writes_gated`, `write_budget_bytes`), and `cache.deduplicated_kv_tokens`.
- 1.4.0 adds no removed or renamed keys — 106 additive keys only, none of them required by the DTO. The four the tray reads nothing from yet are root-level `verify_rows` (`auto` | `all`), `streamed_experts`, `streamed_table`, and `kv_spill`. Its new spawn flags are `--expert-memory`, `--ple-memory`, `--sparse-kv-memory` (all `auto`, a size, or — for the first two — `off`) and `--verify-rows auto|all`. `--max-context` now accepts `M` as a **million** (not a mebibyte) up to `MAX_YARN_CONTEXT_TOKENS` = 1,010,000; above the 262,144 native window the engine applies static YaRN, which changes output at every length. `--max-cache-disk` auto became a quarter of volume free space beyond a 10G floor (5% under 200G), still capped at 32G.
- 1.4.1 adds no removed or renamed keys. Adds `kv.window` (`window_pages`, `trim`, `full_pages`, `slim_pages`, `slim_bytes`, etc.) and `memory_plan.kv_window` (`slim_page_bytes`, `floor_pages`) for sliding-window KV models (Flint). Low-memory warmup release, faster base M3/M4 MoE kernels, and autonomous reasoning model support (Flint).
- 1.5.0 adds no removed or renamed keys. A live probe against 1.5.0 compared with the 1.4.0 capture (`Tests/Fixtures/`) differs by exactly one root key: `reasoning_switch` (bool — whether reasoning effort toggles the model's thinking). The sections the DTO had never decoded are now mirrored: `verify_rows`, `streamed_table`, `kv_spill` (1.4.0+), and `memory_audit`, `model_timing`, `warmup`, `draft_context` (1.3.2+). Deliberately still unmodelled: `frontend` (§ 4.3 forbids it as a live gauge), plus `latency`, `http`, `images`, `image_cache`, `grammar_cache`, `response_store`, `tokenizer_cache`, `constraint_masks`, `loop`, `vision`, `input_modalities`, `chat_template` and `schema_version` — nothing in this app branches on the schema number.
- 1.6.0 raises `schema_version` to **8** (`PROTOCOL_VERSION` 11 → 12, which this app never speaks). Two keys are deleted — `kv_spill.history_stream.contended_commands` and `memory_plan.budget.resident_kv_bytes` — neither of which the DTO read, so nothing breaks. A request ended by a stop sequence now counts under `requests.completed` instead of `requests.cancelled`, which raises the Statistics "completed" figure for the same workload. Added: `metrics.ttft_parts_ms` (per-request first-token time split into `own_prefill`, `claim_wait`, `decode`, `other_prefill`, `rest`; mirrored as `Metrics.ttftPartsMs`) and `metrics.decode_gap_causes` (six `{gaps, ms}` causes plus a bare `prefill_ms` number — not mirrored, no consumer). New spawn flags: none — `splash serve`'s flag list is identical in 1.5.0 and 1.6.0 (30 each). `--ane`, `--idle-sleep` and `--max-image-patches` are engine-side arguments the server derives from `--disable-ane`, `--allow-idle-sleep` and `--max-image-pixels`, so no tray control is missing; `--allow-idle-sleep` (splash 1.4.0+) had no Settings field until now. `--max-context`'s ceiling is unchanged at `MAX_YARN_CONTEXT_TOKENS` = 1,010,000 (1.5.0 already parsed the same bound), and `--max-cache-disk auto` shrinks or disables itself when the volume runs short. Capture: `Tests/Fixtures/status_schema8_1_6_0.json`.
- 1.6.1 keeps `schema_version` at **8** (`PROTOCOL_VERSION` 12 → 13, internal) and adds no removed or renamed key. Additive: `console.dropped_lines` (composed server-side in `server/diagnostics.py`, which is why a source diff of `Status.cpp` alone under-reports this release), `memory_governor.count_checks` (`covered`, `overcounted`, `short_releases`), `metal.pipelines_created_while_serving`, `kv_spill.releases`/`released_pages`, and `tokenizer_cache.misses`/`evictions` (`server/tokenization.py`). None has a tray consumer. New spawn flag: `--activations auto|bf16` (default `auto`), now a Settings row; ceilings are unchanged (`MAX_YARN_CONTEXT_TOKENS` = 1,010,000, same size units). Behaviour: `auto` rounds activations to INT8 where the GPU multiplies 8-bit twice as fast (M5+), about a quarter off the 27B's first token against a next-token KL of ~2.2e-3 versus bf16; `--expert-memory auto` is elastic and `--ple-memory auto` caps its row cache at a 128K prompt's rows; the tokenizer prompt cache holds 16 conversations within a 4-prompt storage budget (4 before); a server that stops restarting its engine now exits 69 instead of staying up with 500s, which the tray already renders as `.stopped`; logs name each request (`Done · request N · …`). Live 1.6.1 probe confirms all of it (47 root keys, schema 8; `tokenizer_cache.capacity` 16; `--activations {auto,bf16}` advertised). Capture: `Tests/Fixtures/status_schema8_1_6_1.json`.
- 1.7.0 keeps `schema_version` at **8** (`PROTOCOL_VERSION` 13 → 14, internal) and adds no removed or renamed key. Additive: `reasoning_effort` at root (the server-wide override, `null` unless `--reasoning-effort` is set; composed in `server/frontend.py`, so a `Status.cpp` + `backend.py` read misses it), `state.idle_cached_cells`, `disk.written_last_hour_bytes`/`written_last_day_bytes` (SSD write totals, also in `/metrics`), and `metrics.ttft_parts_ms.unit_wait` (a sixth part; the part names are a table in `runtime/engine/RuntimeMetrics.hpp`, so a per-literal key grep misses it — compare `dev/tests/engine/status_golden.json` instead). New spawn flags: `--cached-states int8|exact` (default `int8`: cached recurrent states store INT8 codes under either `--state-format`, about a quarter of an fp32 state, and a restored state can differ at near ties; `exact` keeps the format's precision so a restore is exact), `--reasoning-effort EFFORT` (forces every request's effort; `parse_args` refuses it together with `--default-reasoning-effort`) and `--chat-template-file FILE` (a Jinja template read once at startup). No flag was removed: `--language-only`, `--draft-model` and `--offline` are still accepted. `--host` now also takes `unix:PATH` (the tray passes `--host` only when the bind scope is not loopback, and only when the binary advertises the flag). `--verify-rows` is no longer gated on streamed experts: `auto` now chooses a verify step for dense models too. Ceilings are unchanged (`MAX_YARN_CONTEXT_TOKENS` = 1,010,000, same size units). Behaviour: persistent caches from 1.6.x start cold once and the first model start calibrates decode; the SSD quota tracks the space cached pages occupy on APFS. Live probe (48 root keys, schema 8, `unit_wait` populated) captured as `Tests/Fixtures/status_schema8_1_7_0.json`.
- 1.7.1–1.7.5 keep `schema_version` at **8** (`PROTOCOL_VERSION` 14 → 17, internal). Removed keys (1.7.4 SWA rework): `kv.window.{trim,full_pages,slim_pages,slim_bytes,trimmed_pages}` (replaced by `kv.window.window_units`) and `memory_plan.budget.kv_window.slim_page_bytes`. Additive keys include root `tool_calls` and `structured_output`, `admission.stalled_wait_ms`, `cache.{prompt_tokens,reused_disk_tokens,token_hit_rate,reuse_ends}`, `disk.{spilled_kv_read_bytes,weights_read_bytes,kv_rewrites,kv_rewritten_bytes,off_reason,written_by,damage,quota_given_up}`, `requests.timed_out`, `memory_plan.model.memory.{page_table_bytes,window_table_bytes}`, `memory_plan.budget.{default_lanes_context_tokens,cached_states_bytes,kv_smallest_extent_pages,concurrent_requests,more_requests_context_tokens,more_requests_bytes}`, `identity.cache.{cached_states,activations}`, `streamed_experts.slot_bytes`, and dynamic `1..lanes` counts in `scheduler.decode_batches_by_width` / `warmup`. New spawn flags: `--weights original|auto`, `--max-concurrent-requests 1..8` (default 4), `--shutdown-timeout DURATION` (default 5s, max 15s), `--cache-history-spacing TOKENS` (`4K..1010000`, default `8K`), `--sampling-default NAME=VALUE`, `--recalibrate-ane`, and `--draft-revision REVISION`; ceilings stay `MAX_YARN_CONTEXT_TOKENS` = 1,010,000. `--activations` default became model-specific (`bf16` for Inkling-2, `auto` otherwise). Live 1.7.5 probe captured (`Tests/Fixtures/status_schema8_1_7_5.json` with `--max-cache-disk 0`).
- 1.7.6 keeps `schema_version` at **8** (`PROTOCOL_VERSION` 17, internal) and adds no removed or renamed key. Adds Qwen4-35B-A3B (vision), its native 1,048,576-token window and RadixArk's DFlash2 draft. No new spawn flag. `--max-context` and `--cache-history-spacing` now cap at `MAX_CONTEXT_TOKENS` = **1,048,576** (`MAX_YARN_CONTEXT_TOKENS` = 1,010,000 renamed and raised); `M` still means a million, so the tray's old 1,010,000 ceiling rejected valid top-end values and is now 1,048,576. The 1.7.5 capture has no `kv_spill` because it was taken with `--max-cache-disk 0`; a live server with SSD caching has that branch, which is config, not schema.
- 1.7.7 keeps `schema_version` at **8** (`PROTOCOL_VERSION` 17, internal) and adds no removed or renamed key. New spawn flag: `--loop-adapter DIRECTORY` (a Looped Qwen4 adapter folder holding `loop_adapter_mlx.json`), now a Model-settings row stored per model id and swapped by `ConfigStore.setModel`; probe-gated like the other flags, with a folder missing the manifest refused locally. Reasoning effort accepts `off` as an alias of `none`; the tray normalises it to `none` before launch and labels the Picker row `Off (None)`, so older binaries still get a value they accept. Prompt caching is partitioned by `cache_salt`, reply-end state is reused on Qwen4/Flash-Next follow-ups, decode uses fewer dispatches, and retries/cancellations, SSD-read recovery, image memory release and structured-output validation are fixed — behaviour only, no `/status` key change. Live 1.7.7 probe captured as `Tests/Fixtures/status_schema8_1_7_7.json`.
- 1.8.0 keeps `schema_version` at **8** and adds `--kv-format nvfp4` (Qwen4-family only) and `--ple-file-cache {on,off}` for the streamed PLE table. The tray gates nvfp4 on the literal `nvfp4` in `splash serve --help` (the flag name alone proves nothing) and refuses it for non-Qwen4 targets (`SplashConfig.isQwen4Family`); new `memory_plan` keys are captured in `Tests/Fixtures/memory_plan_1_8_0.json`.
- 1.8.1 keeps `schema_version` at **8** (`PROTOCOL_VERSION` 20, internal). New spawn flags: `--gpu-share` (100 % default, emitted only below it, clamped to 50–100) and `--lora DIRECTORY` (a PEFT adapter folder, stored per model); `--strict-thinking`, which has existed since 1.7.8 as a bare flag, widens to `[auto|on|off]`. `/health` answers 503 while the engine recovers, which `SplashClient.healthIsUp` treats as up. Live 1.8.1 probe captured as `Tests/Fixtures/status_schema8_1_8_1.json`.
- 1.8.2 keeps `schema_version` at **8** (`PROTOCOL_VERSION` 20). Pinned `serve_options.py` and `Status.cpp` reads at 1.8.1 vs 1.8.2 show **no** flag and no key delta — behaviour only, so the DTO needs nothing.
- 1.9.0 keeps `schema_version` at **8** (`PROTOCOL_VERSION` 20, unchanged). New spawn flag: `--decode-gap MS` (default 500 ms, capped at the engine's loop-stall budget); it is not exposed in Settings, so it reaches the server through `extraArgs`. Additive keys: `scheduler.prefill_unit_causes` (five cause buckets, each with `ms`, `rows`, `lanes`, `overdue_leaders`, `long_prompt_ms`), root `step_residual_ms` (one lane-width key per measured lane, null before the first cycle), `warmup.prepared_steps`, `memory_plan.budget.context_bounds.asked`, `memory_plan.budget.typical_requests`, `http.video_frame_bytes`. `warmup.memory_limited_steps` looks removed to a per-literal grep because it moved into a table loop (`Status.cpp:772`) — the live capture still carries it. No consumer for any of the new keys yet. Live 1.9.0 probe captured as `Tests/Fixtures/status_schema8_1_9_0.json` (54 root keys, schema 8, a model whose streamed table reads uncached, so `file_cache` is null).
- 1.9.1 keeps `schema_version` at **8** and adds no removed or renamed key; no `/status` key change was seen on a live server. New spawn flag: `--expert-file-cache {off,on}` (default `off`), now a Settings row. New `--kv-format` value `q4_gs32_zpf16` (Muse Glimmer only), gated on the literal `q4_gs32_zpf16` in `serve --help`.
- 1.9.2 raises `schema_version` to **9** and removes `metrics.current_prefill_batch` and `metrics.current_decode_batch`. The tray reads neither on any release: speeds and draft acceptance come from the growth of the counters beside them. No flag added or removed. `--activations` now defaults to `auto` for Qwen4 and Muse Glimmer. With `--persistent-cache on`, recent reply tokens are stored unencrypted in `splash-replies`. `timings.prompt_n` excludes cached tokens (`cache_n`). Live capture: `Tests/Fixtures/status_schema9_1_9_2.json`.

### 4.2 Model acceptance
`splash serve --model owner/repo[:VARIANT]` resolves targets from metadata alone (`config.json` or GGUF header).
- **Format**: MLX targets require affine 4-bit, group size 64. GGUF targets require native tensor types.
- **Family**: Registry matches `Qwen3.8-27B` (`qwen3_5_text`) and `Qwen3.6-35B-A3B` (`qwen3_5_moe_text`). Repository names play no part.
- Models live under `~/Library/Application Support/Splash/models/<owner>/<name>`. Model discovery is a directory scan of selection symlinks.

### 4.3 Which `/status` keys mean "the GPU is working"
The only live (not lifetime or last-batch) in-flight gauges are:
`scheduler.prefilling`, `scheduler.decoding`, `scheduler.waiting_mask`, `scheduler.queued`, `scheduler.waiting_prefix`, `scheduler.waiting_resources`, `admission.waiting{,_memory,_concurrency}`, `admission.suspended`, `admission.draining`. All read 0 on an idle server.

Traps:
- `metrics.current_{prefill,decode}_batch` (removed in 1.9.2) are **not live** (hold the last batch and stay valid while idle).
- `frontend.active` reads 0 even mid-generation (preparation stage only).
- `cache.hit_rate` is lifetime, not a window. Read `kv.pages_cache` instead.
- There is no per-client or agent identity on any endpoint; displayed activity is aggregate engine state.

### 4.4 Stale semantics
A status query that times out under heavy GPU work returns the last snapshot with `ready: false` and `transport.status_stale: true`. Must be treated as *stale/last known*, never as *down*. Maps to severity `.warn` (orange).

### 4.5 Request metrics math
- Monotonic stamps: `arrived` → `started` → `firstToken` → `done`.
- `prefill = started → firstToken`, `decode = firstToken → done`, `wall = arrived → done`.
- TTFT includes queue wait, prefix lookup, and prefill of uncached tokens only.
- First emission batch is excluded from tok/s numerator to avoid speculative draft inflation.

### 4.6 `splash serve` CLI surface
The argument parser is strict (`parse_args`); an unknown flag causes an immediate crash-loop (exit 2).
`SplashProcess.buildLaunchArgs` passes up to 35 flags (`--model`, `--port`, `--host`, `--model-dir`, `--max-memory`, `--max-context`, `--kv-format`, `--state-format`, `--cached-states`, `--weights`, `--loop-adapter`, `--lora`, `--max-concurrent-requests`, `--max-cache-disk`, `--allowed-host`, `--max-request-size`, `--max-image-pixels`, `--no-webui`, `--language-only`, `--persistent-cache`, `--cache-dir`, `--idle-release`, `--disable-ane`, `--allow-idle-sleep`, `--served-model-name`, `--announce-served-name`, `--default-reasoning-effort`, `--strict-thinking`, `--gpu-share`, `--expert-memory`, `--ple-memory`, `--sparse-kv-memory`, `--verify-rows`, `--activations`, `--ple-file-cache`). The API key is deliberately absent: it travels in the `SPLASH_API_KEY` environment variable, not on argv.

Flag rules:
- `--state-format` (1.3.2+) accepts `fp32` (default) or `bf16` (halves the storage of running requests' recurrent states). `--cached-states` (1.7.0+) takes `int8` (default) or `exact` and is exposed under Compute settings.
- `--weights` (1.7.4+) takes `original` (default) or `auto` (`Q8_0` quantization for BF16/F16 tensors); `--max-concurrent-requests` (1.7.1+) accepts `1..8` (default `4`). Both are probe-gated under Compute / Memory settings.
- `--max-cache-disk` (1.3.2+) defaults to `auto`, `0` explicitly disables. From 1.4.0 auto is a quarter of volume free space beyond a 10G floor, at most 32G.
- `--expert-memory` / `--ple-memory` (1.4.0+) take `auto`, a size, or `off`; `--sparse-kv-memory` (1.4.0+) takes `auto` or a size, never below the store's floor.
- `--verify-rows` (1.4.0+) takes `auto` (faster; output varies run to run) or `all` (reproducible). Until 1.7.0 the flag mattered only on models whose experts stream.
- `--activations` (1.6.1+) takes `auto` (INT8 where the GPU multiplies 8-bit twice as fast, M5 and later) or `bf16` (every activation bf16 — the setting a run comparable with 1.6.0 needs; pair it with a fresh cache dir, since a persistent cache keeps what an `auto` run prefilled). From 1.7.4 the omitted server default chooses `bf16` for Inkling-2 and `auto` for other models.
- Unexposed flags reachable through `extraArgs`: `--reasoning-effort`, `--chat-template-file` (1.7.0+); `--sampling-default`, `--recalibrate-ane`, `--draft-revision`, `--shutdown-timeout`, `--cache-history-spacing` (1.7.1–1.7.5). `SplashProcess.terminate` / `waitForChildExit` allow `6.0s` before `SIGKILL` so active requests finish draining within `--shutdown-timeout` (default `5s`).
- `--persistent-cache` (1.2.0+) strictly requires SSD cache not turned off with `--max-cache-disk 0`.
- `--idle-release` accepts only `off` or numbers with single `s`/`m`/`h` suffix (`15` = 15 seconds).
- `extraArgs` cannot pass request parameters (e.g. `--temperature` will crash-loop).
- `--allow-idle-sleep` (1.4.0+) is a bare boolean: on lets the Mac sleep while requests run; off (the server default) keeps it awake until they finish.
- `--host` (bind scope) is emitted only for a non-loopback scope and only when the binary advertises it; a missing `--host` keeps loopback rather than exiting 2.
- `--cache-dir` is emitted only paired with `--persistent-cache` (the server exits 2 without it) and only as an absolute path.
- `--strict-thinking` (1.7.8+) is a bare flag for `on`; `auto` needs the 1.8.1 value form, probed from the `--help` synopsis. `--gpu-share` (1.8.1+) emits only below 100, clamped to 50–100. `--ple-file-cache` (1.8.0+, `{on,off}`; `auto` from 1.9.0) is emitted as `--ple-file-cache on`. `--lora` (1.8.1+) takes an existing adapter folder only.
- `--kv-format nvfp4` (1.8.0+) is Qwen4-family only and gated on `nvfp4` appearing in `splash serve --help`.
- Deliberately unexposed — reachable only through `extraArgs`, and no Settings row until a failure shows up: `--queue-size` (default 32; single-user scale, no 503 in the tray's own log), `--request-timeout` (default none; anything shorter than the worst legitimate 147k-token decode kills real work), `--thinking-token-budget` (default none; `thinking_token_budget` is a request body field, so a server-wide default would cap only the clients that sent none) and `--decode-gap` (1.9.0+; default 500 ms, capped at the engine's loop-stall budget).
- Reasoning effort is a prompt template variable, not an engine flag. All seven names (`none minimal low medium high xhigh max`) are accepted on every reasoning model; `/v1/models`' `reasoning.efforts` lists only the efforts whose prompts render *differently*, so aliases collapse — `high`/`max` into `xhigh`, `minimal` into `low`. A model advertising `["low","medium","xhigh"]` still accepts `high`; it just renders as `xhigh`. From 1.7.7 `off` is accepted as an alias of `none`; the tray normalises it before emitting and labels the Picker row `Off (None)`. The `default` field is `--default-reasoning-effort` (or `SPLASH_DEFAULT_REASONING_EFFORT`), applied only to requests that send none.

### 4.7 Memory, SSD cache & quotas
- State growth is charged against `memory_governor.charged_bytes`.
- The SSD quota (`--max-cache-disk`) is a reservation gate: `disk.used_bytes` is the whole use (includes KV). Pinned/adopted content may keep snapshot above 100% until swept.
- The physical prefix cache lives in `~/Library/Caches/Splash/prefix-cache` by default (14-day retention); `--cache-dir` overrides the folder, and "Reset disk cache" wipes whichever folder is configured.
- `--persistent-cache` needs a live tier: `--max-cache-disk` defaults to `auto` (nil here, ≤ 32 GiB) and only an explicit `0` turns the tier off. `SplashConfig.diskTierIsOn` is the single rule; the Settings toggle and the spawn path both use it.

### 4.8 Console lines and request tracing
`splash serve` prints one human line per request, mirrored in `SplashLog`. Never parse console lines for data `/status` provides. For local request source tracing, `Scripts/splash-trace-inject.sh` temporarily instruments the Homebrew Cellar `server.py` with `SPLASH_DEBUG=1`.

## 5. Listener ownership & config sync

The listener on `config.port` **is** the managed server. There is no "external" state: whoever ran `splash serve`, the tray owns the port and may stop, restart and read it.

- `start()` adopts a live listener instead of killing it (`adopt_listener port=… pids=…`); `reconcile()` adopts one it discovers mid-poll. Both record the argv via `sysctl KERN_PROCARGS2` (`ps` only as a fallback).
- At launch the app rewrites its config from that argv: model, memory, context, KV format, idle release, adapters, cache flags. Process flags are the authority; a flag the server does not carry resets the field to its default (absent means default), so the config describes what runs rather than what was last intended.
- Not synced, because they are app preferences rather than server flags: `port`, `autoStart`, `autoRecover`, `stopOnQuit`, `startOnLogin`, dashboard/tray toggles, benchmark history.
- The CLI surface moves with splash releases, so two gates exist: a flag the tray cannot map is reported (`config_synced_from_server … unknown_flags=…`), and an `extraArgs` flag missing from `splash serve --help` is dropped at spawn (`extra_args_dropped unverified=… reason=not in --help`). Nothing is dropped when the `--help` probe itself fails.
- Restart guards are about **model substitution, not ownership**: `hardRestart` and `resetDiskCache` refuse when the live model differs from the configured one unless the caller passes `force`, which only a user-confirmed dialog does.
- **Automatic recovery**: a managed server that ends without the app asking (a crash, or a stop outside the app — Ctrl-C in a terminal included) is started again with the saved settings, at most 3 times in 10 minutes (`RecoveryLimit`; the Settings toggle "Restart server automatically", on by default). It never fires after a stop asked for in the app, while a restart is in flight, for a server that never reached `.running`, or while the remembered pid is still alive — a missed health answer never spawns over a live server. A stop asked for in the app survives the ending server's last healthy polls: a listener is a fresh story only when its kernel start time is after the stop (never by pid, a launcher's child can hold the port), and a stop whose port check got no answer stopped nothing and leaves the server recoverable. A server the recovery itself started that ends before it is ready counts as the next attempt; one the user started that never got ready is still not started again. The restart rides the same queue and the same model guard as a manual restart, and it does not reset the count; at the limit the app shows the blocked dialog once and leaves the server stopped.
- Known trade-off: a config edited while the app was closed is overwritten by the next adoption. The app is the only intended way to manage splash, so its config follows the server.

## 6. The MCP path

Agents reach the app through a built-in MCP listener on `127.0.0.1:9001` (Settings → App, off by default; `MCPRequest.authorize` gates every request before anything answers it, and `MCPServer` serves `status`, `list_models` and `load_model`). The listener's life follows the app's own plumbing: the config sink calls `MCPController.syncEnabled` on every config change, so the saved flag and the API key reach a running listener without Settings being opened, and the `/status` poll writes the snapshot and the `load_model` facts the tools answer from — never a value an earlier poll left behind. A `load_model` the gate allows is decided once and then runs on the main actor (`AgentSwitchRunner`), which saves the model through the config sink's existing path and drives the Live tab banner; the switch can be undone once from the ready banner, back to the model that served before, and a user's own pick always wins. The live traffic a switch is judged against is the count of open requests in that same poll (`status.activeRequests`); a busy refusal names that count ("N requests are still running"), and the banner counts the switch's own elapsed seconds.
