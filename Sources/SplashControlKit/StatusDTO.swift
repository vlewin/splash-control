import Foundation

/// Codable mirror of `GET /status` as served by splash 1.2.0–1.9.1
/// (`schema_version` 6 through 8; 1.6.0 raises it to 8).
/// Optional everywhere the server may omit a key; consumers must tolerate nils.
/// Keys this DTO does not model yet (`latency`, `frontend`, `response_store`,
/// `image_cache`, `grammar_cache`, `tokenizer_cache`, `http`,
/// `constraint_masks`, `loop`, `vision`, `input_modalities`, `chat_template`,
/// `schema_version`, `step_residual_ms` and `scheduler.prefill_unit_causes`
/// (1.9.0+), and the detail nested inside `streamed_table` and
/// `kv_spill`) are ignored by Codable — `frontend` deliberately, per
/// ARCHITECTURE.md § 4.3, and `schema_version` because nothing here branches on
/// it. `recent_requests` is absent from every release to date — keep it optional.
///
/// **Schema 6 renamed four keys and deleted seven.** The tray can run against an
/// adopted server of either version (it resolves a binary but adopts whatever is
/// already listening), so each rename decodes *both* spellings and the app-facing
/// name is a computed property that prefers the schema 6 one. Keys with no
/// successor were deleted rather than kept as permanently-nil fields — a field
/// that can only ever be nil is worse than no field, because it looks like data.
/// `Scripts/check_core.sh` asserts every key declared here is one the server
/// actually sends; that check is what caught this batch.
///
/// Schema 8 (splash 1.6.0) deletes `kv_spill.history_stream.contended_commands`
/// and `memory_plan.budget.resident_kv_bytes`, neither of which this DTO read,
/// and counts a request a stop sequence ended under `requests.completed` rather
/// than `requests.cancelled`. It adds `metrics.ttft_parts_ms`, modelled below,
/// and `metrics.decode_gap_causes`, which is deliberately not modelled: its map
/// is six `{gaps, ms}` objects plus a bare `prefill_ms` number, so a typed field
/// would need a wrapper nobody consumes.
public struct StatusDTO: Codable, Equatable {
  public init() {}
  public var ready: Bool?
  public var maximumContextTokens: Int?
  public var memoryPressure: String?
  /// splash 1.3.1+: macOS thermal throttling state ("nominal", "fair", "serious", "critical").
  public var thermalState: String?
  public var instance: Instance?
  public var admission: Admission?
  public var requests: Requests?
  public var scheduler: Scheduler?
  public var metrics: Metrics?
  public var metal: Metal?
  public var transport: Transport?
  public var memoryPlan: MemoryPlan?
  public var memoryActual: MemoryActual?
  public var memoryGovernor: Governor?
  public var kv: KV?
  public var state: State?
  public var cache: Cache?
  public var disk: Disk?
  public var identity: Identity?
  /// splash 1.2.1+. Absent on 1.2.0 and earlier, which is why every key is
  /// optional and why `StatsModel.weightsReleased` keeps a fallback.
  public var weights: Weights?
  /// splash 1.3.0+: the prefill FFN's Neural Engine split. `state` is `split`
  /// while it serves, `off` when startup left the GPU alone, `stopped` once the
  /// breaker stopped it (until engine restart).
  public var aneFfn: AneFfn?
  /// splash 1.3.2+: live in-flight request snapshots.
  public var activeRequests: [ActiveRequest]?
  /// splash 1.4.0+: the routed-expert store of a MoE target. Absent for a
  /// dense model and on older releases.
  public var streamedExperts: StreamedExperts?
  /// splash 1.4.0+: rows of a draft block the decode cycles verify — the mode
  /// `--verify-rows` *resolved to* ("auto" | "all"), not what the user typed.
  public var verifyRows: String?
  /// splash 1.4.0+: the streamed PLE table. The server sends `null` when no
  /// table streams, which decodes to nil here.
  public var streamedTable: StreamedTable?
  /// splash 1.4.0+: KV spilled to the SSD tier. Absent for a target whose KV
  /// stays resident (`memory_plan.budget.kv_spill` is null).
  public var kvSpill: KVSpill?
  /// splash 1.3.2+: the engine's own breakdown of what its allocations are.
  public var memoryAudit: MemoryAudit?
  /// splash 1.3.2+: GPU vs wall time of the last and all prefill/decode commands.
  public var modelTiming: ModelTiming?
  /// splash 1.3.2+: which warmup steps actually ran.
  public var warmup: Warmup?
  /// splash 1.3.2+: draft-context row bookkeeping — rows materialised versus
  /// rows the engine avoided by reusing a cached context.
  public var draftContext: DraftContext?
  /// splash 1.5.0+: whether a request's reasoning effort toggles the model's
  /// thinking at all (`false` for Flint, whose model decides each turn).
  public var reasoningSwitch: Bool?
  /// splash 1.8.1+: how much of the GPU the engine keeps busy, and the time its
  /// pauses held commands back. percent 100 / pausedMs 0 is the unpaced default.
  public var gpuShare: GPUShare?
  /// splash 1.8.1+: the mode the server actually runs (off · on · auto) and how
  /// many requests it held at a thinking block's start.
  public var strictThinking: StrictThinking?
  /// splash 1.8.1+: vision preparation size, arena and embedding cache.
  public var images: Images?

  public enum CodingKeys: String, CodingKey {
    case ready
    case maximumContextTokens = "maximum_context_tokens"
    case memoryPressure = "memory_pressure"
    case thermalState = "thermal_state"
    case instance
    case admission, requests, scheduler, metrics, metal, transport
    case memoryPlan = "memory_plan"
    case memoryActual = "memory_actual"
    case memoryGovernor = "memory_governor"
    case kv, state, cache, identity, disk, weights
    case aneFfn = "ane_ffn"
    case activeRequests = "active_requests"
    case streamedExperts = "streamed_experts"
    case verifyRows = "verify_rows"
    case streamedTable = "streamed_table"
    case kvSpill = "kv_spill"
    case memoryAudit = "memory_audit"
    case modelTiming = "model_timing"
    case warmup
    case draftContext = "draft_context"
    case reasoningSwitch = "reasoning_switch"
    case gpuShare = "gpu_share"
    case strictThinking = "strict_thinking"
    case images
  }

  /// splash 1.3.2+: Live request snapshot from `/status.active_requests`.
  public struct ActiveRequest: Codable, Equatable {
    public var id: UInt64?
    public var phase: String?
    public var priority: String?
    public var promptTokens: UInt64?
    public var promptProcessed: UInt64?
    public var generatedTokens: UInt64?
    public var maxNewTokens: UInt64?
    public var ageMs: Double?

    public enum CodingKeys: String, CodingKey {
      case id, phase, priority
      case promptTokens = "prompt_tokens"
      case promptProcessed = "prompt_processed"
      case generatedTokens = "generated_tokens"
      case maxNewTokens = "max_new_tokens"
      case ageMs = "age_ms"
    }
  }

  /// splash 1.2.1+. The engine
  /// unwires backend buffers and frees the weights `idle_release_seconds`
  /// after the last request, restoring them on the next one.
  public struct Weights: Codable, Equatable {
    /// Nil when idle release is disabled (`--idle-release off`) — the server
    /// reports infinity, and there is no honest finite figure to show.
    public var idleReleaseSeconds: Double?
    /// The authoritative "weights are paged out right now". Before 1.2.1
    /// nothing published this and `StatsModel.weightsReleased` inferred it.
    public var released: Bool?
    /// How many times the weights have been restored since launch.
    public var restores: UInt64?
    /// splash 1.3.1+: How many times weight restores failed or timed out.
    public var restoreFailures: UInt64?
    /// splash 1.3.2+: Whether model weights are actively being restored into memory.
    public var restoring: Bool?
    public enum CodingKeys: String, CodingKey {
      case idleReleaseSeconds = "idle_release_seconds"
      case released, restores, restoring
      case restoreFailures = "restore_failures"
    }
  }

  /// splash 1.3.0+: the prefill FFN's Neural Engine split — how much of the
  /// prefill FFN the engine routes to the Neural Engine, and what it has run
  /// since engine start. Absent on 1.2.x, which is why every key is optional.
  public struct AneFfn: Codable, Equatable {
    /// `split` while serving, `off` when startup left the GPU alone,
    /// `stopped` once the breaker stopped it (until engine restart).
    public var state: String?
    /// Fraction of the FFN's channels routed to the Neural Engine; 0 when off.
    public var share: Double?
    /// Minimum prompt-chunk size, in rows, the split applies to; 0 when off.
    public var minimumRows: Int?
    /// The start's outcome, or why the split stopped. Unbounded free text from
    /// the engine (a full sentence) — diagnostics only; never render it raw in
    /// the UI or a log line.
    public var reason: String?
    /// Prefill commands the split ran, and the Neural Engine's evaluations in
    /// them, since engine start.
    public var splitCommands: UInt64?
    public var evaluations: UInt64?
    /// The Neural Engine's milliseconds over those evaluations.
    public var aneMs: Double?
    /// Chunks the GPU ran again alone after the split's work for them failed.
    public var reruns: UInt64?
    public enum CodingKeys: String, CodingKey {
      case state, reason, reruns, evaluations
      case share
      case minimumRows = "minimum_rows"
      case splitCommands = "split_commands"
      case aneMs = "ane_ms"
    }
  }

  /// splash 1.4.0+. `slots < experts` means the store streams: only that many
  /// experts stay resident and the rest are read from the SSD as tokens
  /// route them.
  public struct StreamedExperts: Codable, Equatable {
    public var arenaBytes: UInt64?
    public var slots: Int?
    public var experts: Int?
    public enum CodingKeys: String, CodingKey {
      case slots, experts
      case arenaBytes = "arena_bytes"
    }
  }

  /// splash 1.4.0+: the streamed PLE table's cache. `cachedRows / cacheCapacityRows`
  /// is how full it is; `readErrors` and `poisoned` are the failure signals, and
  /// `failure` is empty while the table is healthy.
  public struct StreamedTable: Codable, Equatable {
    public var table: String?
    public var tableBytes: UInt64?
    public var cacheBytes: UInt64?
    public var cacheCapacityRows: UInt64?
    public var cachedRows: UInt64?
    public var evictions: UInt64?
    public var readBytes: UInt64?
    public var readRetries: UInt64?
    public var readErrors: UInt64?
    public var poisoned: Bool?
    public var failure: String?
    public var prefill: StageCounters?
    public var decode: StageCounters?
    public var fileCache: FileCache?
    public enum CodingKeys: String, CodingKey {
      case table, evictions, poisoned, failure, prefill, decode
      case tableBytes = "table_bytes"
      case cacheBytes = "cache_bytes"
      case cacheCapacityRows = "cache_capacity_rows"
      case cachedRows = "cached_rows"
      case readBytes = "read_bytes"
      case readRetries = "read_retries"
      case readErrors = "read_errors"
      case fileCache = "file_cache"
    }

    /// splash 1.8.1+: macOS file-cache counters for the table's spans. The key
    /// is present but `null` when the table is read directly. `cached` is a
    /// bool upstream (`CachedSpansStats::cached`, runtime/model/WeightSource.hpp),
    /// not a counter: decoding it as a number fails the whole `/status` payload.
    public struct FileCache: Codable, Equatable {
      public var bytes: UInt64?
      public var cached: Bool?
      public var samples: UInt64?
      public var drops: UInt64?
    }
  }

  /// splash 1.4.0+: per-phase stage counters of the streamed table. `hitRate` is
  /// `hit_rows / requested_rows`, so it is a ratio the server already computes —
  /// do not recompute it from the row counts.
  public struct StageCounters: Codable, Equatable {
    public var stages: UInt64?
    public var requestedRows: UInt64?
    public var uniqueRows: UInt64?
    public var hitRows: UInt64?
    public var readRows: UInt64?
    public var hitRate: Double?
    public var readStages: UInt64?
    public var cachedStages: UInt64?
    public var cachedReadRows: UInt64?
    public enum CodingKeys: String, CodingKey {
      case stages
      case requestedRows = "requested_rows"
      case uniqueRows = "unique_rows"
      case hitRows = "hit_rows"
      case readRows = "read_rows"
      case hitRate = "hit_rate"
      case readStages = "read_stages"
      case cachedStages = "cached_stages"
      case cachedReadRows = "cached_read_rows"
    }
  }

  /// splash 1.4.0+: KV on the SSD tier. Only the counters that say whether
  /// spilling is *happening* are mirrored; the block cache and history-stream
  /// detail inside `kv_spill` is engine-internal.
  public struct KVSpill: Codable, Equatable {
    public var spillMoves: UInt64?
    public var unspills: UInt64?
    public var rewrites: UInt64?
    public var indexRunwayBytes: UInt64?
    public var quota: SpillQuota?
    public var requests: SpillRequests?
    public enum CodingKeys: String, CodingKey {
      case quota, requests
      case spillMoves = "spill_moves"
      case unspills
      case rewrites
      case indexRunwayBytes = "index_runway_bytes"
    }
  }

  public struct SpillQuota: Codable, Equatable {
    public var activeLimitBytes: UInt64?
    public var heldBytes: UInt64?
    public var committedBytes: UInt64?
    public var revoked: UInt64?
    public enum CodingKeys: String, CodingKey {
      case revoked
      case activeLimitBytes = "active_limit_bytes"
      case heldBytes = "held_bytes"
      case committedBytes = "committed_bytes"
    }
  }

  /// Requests counted by how they started. `refused` says *why* a start could
  /// not spill: quota exhausted, write budget, or the tier closed.
  public struct SpillRequests: Codable, Equatable {
    public var spill: UInt64?
    public var resident: UInt64?
    public var converted: UInt64?
    public var bounded: UInt64?
    public var lengthEnds: UInt64?
    public var waitingQuota: UInt64?
    public var refused: RefusedStarts?
    public enum CodingKeys: String, CodingKey {
      case spill, resident, converted, bounded, refused
      case lengthEnds = "length_ends"
      case waitingQuota = "waiting_quota"
    }
  }

  public struct RefusedStarts: Codable, Equatable {
    public var quota: UInt64?
    public var writeBudget: UInt64?
    public var closed: UInt64?
    public enum CodingKeys: String, CodingKey {
      case quota, closed
      case writeBudget = "write_budget"
    }
  }

  /// splash 1.3.2+: the engine's audit of its own memory. `valid` is false when
  /// the audit could not be taken, in which case `error` names the reason and
  /// the byte figures are not meaningful.
  public struct MemoryAudit: Codable, Equatable {
    public var scope: String?
    public var valid: Bool?
    public var error: String?
    public var categorizedBytes: UInt64?
    public var backendUnclassifiedBytes: UInt64?
    public var deviceUntrackedBytes: UInt64?
    public var devicePeakDeviationBasisPoints: UInt64?
    public var actualHeadroomBytes: UInt64?
    public var backendAllocatedBytes: UInt64?
    public var deviceCurrentAllocatedBytes: UInt64?
    public var devicePeakAllocatedBytes: UInt64?
    public var backendPeakAllocatedBytes: UInt64?
    public enum CodingKeys: String, CodingKey {
      case scope, valid, error
      case categorizedBytes = "categorized_bytes"
      case backendUnclassifiedBytes = "backend_unclassified_bytes"
      case deviceUntrackedBytes = "device_untracked_bytes"
      case devicePeakDeviationBasisPoints = "device_peak_deviation_basis_points"
      case actualHeadroomBytes = "actual_headroom_bytes"
      case backendAllocatedBytes = "backend_allocated_bytes"
      case deviceCurrentAllocatedBytes = "device_current_allocated_bytes"
      case devicePeakAllocatedBytes = "device_peak_allocated_bytes"
      case backendPeakAllocatedBytes = "backend_peak_allocated_bytes"
    }
  }

  /// splash 1.3.2+: GPU time spans Metal command buffers, wall time the whole
  /// command, so the gap between them is host work — the figure the ANE split
  /// shows up in.
  public struct ModelTiming: Codable, Equatable {
    public var scope: String?
    public var prefill: PhaseTiming?
    public var decode: PhaseTiming?
    public enum CodingKeys: String, CodingKey {
      case scope, prefill, decode
    }
  }

  public struct PhaseTiming: Codable, Equatable {
    public var lastGpuMs: Double?
    public var lastWallMs: Double?
    public var totalGpuMs: Double?
    public var totalWallMs: Double?
    public enum CodingKeys: String, CodingKey {
      case lastGpuMs = "last_gpu_ms"
      case lastWallMs = "last_wall_ms"
      case totalGpuMs = "total_gpu_ms"
      case totalWallMs = "total_wall_ms"
    }
  }

  /// splash 1.3.2+: which warmup steps ran. A step missing from the list below
  /// means it was skipped, usually because the memory budget would not fit it
  /// (`memoryLimitedSteps` names those).
  public struct Warmup: Codable, Equatable {
    public var prefill2048: Bool?
    public var decodeB1: Bool?
    public var decodeB2: Bool?
    public var decodeB3: Bool?
    public var decodeB4: Bool?
    public var compositeStateRestore: Bool?
    public var memoryLimitedSteps: [String]?
    public var detail: String?
    public enum CodingKeys: String, CodingKey {
      case prefill2048 = "prefill_2048"
      case decodeB1 = "decode_b1"
      case decodeB2 = "decode_b2"
      case decodeB3 = "decode_b3"
      case decodeB4 = "decode_b4"
      case compositeStateRestore = "composite_state_restore"
      case memoryLimitedSteps = "memory_limited_steps"
      case detail
    }
  }

  /// splash 1.3.2+: draft-context rows. `avoidedRows` over
  /// `targetPrefillRows` is the share of prefill the engine skipped by reusing
  /// a cached context.
  public struct DraftContext: Codable, Equatable {
    public var targetPrefillRows: UInt64?
    public var promptEndRows: UInt64?
    public var materializationRows: UInt64?
    public var avoidedRows: UInt64?
    public var restoreSkipped: UInt64?
    public var resets: UInt64?
    public enum CodingKeys: String, CodingKey {
      case resets
      case targetPrefillRows = "target_prefill_rows"
      case promptEndRows = "prompt_end_rows"
      case materializationRows = "materialization_rows"
      case avoidedRows = "avoided_rows"
      case restoreSkipped = "restore_skipped"
    }
  }

  public struct GPUShare: Codable, Equatable {
    public var percent: Int?
    public var pausedMs: Double?
    public enum CodingKeys: String, CodingKey {
      case percent
      case pausedMs = "paused_ms"
    }
  }

  public struct StrictThinking: Codable, Equatable {
    public var mode: String?
    public var requests: UInt64?
    public var thinkingOpenAtLength: UInt64?
    public enum CodingKeys: String, CodingKey {
      case mode, requests
      case thinkingOpenAtLength = "thinking_open_at_length"
    }
  }

  public struct Images: Codable, Equatable {
    public var pixelsRequested: UInt64?
    public var encodes: UInt64?
    public var embeddingReuses: UInt64?
    public var embeddingEvictions: UInt64?
    public var arenaBytes: UInt64?
    public var cachedBytes: UInt64?
    public var stateHeldBytes: UInt64?
    public var rowsBytes: UInt64?
    public enum CodingKeys: String, CodingKey {
      case encodes
      case pixelsRequested = "pixels_requested"
      case embeddingReuses = "embedding_reuses"
      case embeddingEvictions = "embedding_evictions"
      case arenaBytes = "arena_bytes"
      case cachedBytes = "cached_bytes"
      case stateHeldBytes = "state_held_bytes"
      case rowsBytes = "rows_bytes"
    }
  }

  public struct Instance: Codable, Equatable {
    public var model: String?
    public var port: Int?
    public var startedAt: Double?
    public enum CodingKeys: String, CodingKey {
      case model, port
      case startedAt = "started_at"
    }
  }

  public struct MemoryPlan: Codable, Equatable {
    public struct Device: Codable, Equatable {
      public var deviceName: String?
      /// Total physical RAM. Duplicate of `budget.physical_memory_bytes`;
      /// taken from `device` because that is the hardware, not the plan.
      public var physicalMemoryBytes: UInt64?
      enum CodingKeys: String, CodingKey {
        case deviceName = "device_name"
        case physicalMemoryBytes = "physical_memory_bytes"
      }
    }
    /// splash's resolved architecture family (`Qwen3.6-35B-A3B`,
    /// `Qwen3.8-27B`) — independent of the repository id in `instance.model`.
    /// Prism Bonsai lives in repo `prism-ml/…` but resolves to family
    /// `Qwen3.8-27B`, so key per-model constants on this, not the repo id.
    public struct Model: Codable, Equatable {
      public var modelName: String?
      public var maximumContextTokens: Int?
      /// splash 1.3.2+: recurrent state storage format ("fp32" | "bf16").
      public var stateFormat: String?
      /// The model's fixed weight cost, in three pieces. Constant for a
      /// given model — a floor, not a time series, so it belongs on a chart
      /// as a reference line rather than a plotted series.
      public var memory: ModelMemory?
      /// splash 1.8.0+: bytes one KV page occupies.
      public var kvPageBytes: UInt64?
      /// splash 1.8.0+: tokens one KV page covers.
      public var kvPageTokens: Int?
      enum CodingKeys: String, CodingKey {
        case modelName = "model_name"
        case maximumContextTokens = "maximum_context_tokens"
        case stateFormat = "state_format"
        case memory
        case kvPageBytes = "kv_page_bytes"
        case kvPageTokens = "kv_page_tokens"
      }
    }

    public struct ModelMemory: Codable, Equatable {
      public var targetWeightsBytes: UInt64?
      public var draftWeightsBytes: UInt64?
      public var visionWeightsBytes: UInt64?
      enum CodingKeys: String, CodingKey {
        case targetWeightsBytes = "target_weights_bytes"
        case draftWeightsBytes = "draft_weights_bytes"
        case visionWeightsBytes = "vision_weights_bytes"
      }
      /// Sum of the weights actually loaded. Deliberately not
      /// `budget.fixed_runtime_bytes`, which additionally folds in the
      /// pipeline/overhead/kv-staging reserves and so is a different,
      /// larger number.
      public var totalWeightsBytes: UInt64? {
        let parts = [targetWeightsBytes, draftWeightsBytes, visionWeightsBytes].compactMap { $0 }
        return parts.isEmpty ? nil : parts.reduce(0, +)
      }
    }
    public var device: Device?
    public var model: Model?
    /// The engine's hard memory ceiling (`--max-memory`). The restart guard
    /// scales its headroom threshold against this, so the meaning of
    /// "nearly out of room" is the same on a 20 GiB and a 256 GiB budget.
    public var budget: Budget?
    /// The model's **native** context window. This is the ceiling, not what
    /// the server serves: the enforced limit is the top-level
    /// `maximumContextTokens` (= min(native, memory budget, --max-context)).
    public var maximumContextTokens: Int?
    public enum CodingKeys: String, CodingKey {
      case device, model, budget
      case maximumContextTokens = "maximum_context_tokens"
    }

    public struct Budget: Codable, Equatable {
      public var hardBudgetBytes: UInt64?
      /// splash 1.8.0+: working set the plan wants resident, below the hard
      /// ceiling in `hardBudgetBytes`.
      public var recommendedWorkingSetBytes: UInt64?
      /// splash 1.8.0+: smallest budget the model can run at at all.
      public var minimumRequiredBytes: UInt64?
      /// splash 1.8.0+: tokens the KV cache can hold at the planned budget.
      public var kvCapacityTokens: Int?
      /// splash 1.8.0+: requests the engine admits at once.
      public var concurrentRequests: Int?
      enum CodingKeys: String, CodingKey {
        case hardBudgetBytes = "hard_budget_bytes"
        case recommendedWorkingSetBytes = "recommended_working_set_bytes"
        case minimumRequiredBytes = "minimum_required_bytes"
        case kvCapacityTokens = "kv_capacity_tokens"
        case concurrentRequests = "concurrent_requests"
      }
    }
  }

  /// Why a request is not running yet. Sub-counters say *which* limit bit;
  /// `waiting` is their total.
  public struct Admission: Codable, Equatable {
    public var waiting: Int?
    public var waitingMemory: Int?
    public var waitingConcurrency: Int?
    /// Admission's own marks (upstream b6570dd): requests held behind one
    /// refused memory, and requests waiting on a disk restore. On the wire
    /// since 1.2.0; the DTO simply never mirrored them. Not sub-counters of
    /// `waiting` — `waiting` stays memory + concurrency — so never sum these
    /// into the dot.
    public var heldBehindRefusal: Int?
    public var restoring: Int?
    public var suspended: Int?
    public var draining: Bool?
    public var oldestWaitMs: Double?
    /// splash 1.7.x+: wait time of requests stalled behind contention.
    public var stalledWaitMs: Double?
    public enum CodingKeys: String, CodingKey {
      case waiting, suspended, draining
      case waitingMemory = "waiting_memory"
      case waitingConcurrency = "waiting_concurrency"
      case heldBehindRefusal = "held_behind_refusal"
      case restoring
      case oldestWaitMs = "oldest_wait_ms"
      case stalledWaitMs = "stalled_wait_ms"
    }
  }

  public struct Requests: Codable, Equatable {
    // Lifetime counters of the current server process — they reset on restart.
    public var submitted: UInt64?
    public var completed: UInt64?
    public var failed: UInt64?
    /// splash 1.7.x+: requests expired under `--request-timeout`.
    public var timedOut: UInt64?
    public enum CodingKeys: String, CodingKey {
      case submitted, completed, failed
      case timedOut = "timed_out"
    }
  }

  /// Live in-flight work, all live gauges (they drop back to 0 when idle —
  /// unlike `metrics.current_*_batch`, which are the *last* batch ever run).
  public struct Scheduler: Codable, Equatable {
    public var queued: Int?
    public var prefilling: Int?
    public var decoding: Int?
    /// Blocked on a grammar/JSON-schema mask: structured output (tool calls).
    public var waitingMask: Int?
    public var waitingPrefix: Int?
    public var waitingResources: Int?
    public var terminal: Int?
    public var decodeBatches: UInt64?
    public enum CodingKeys: String, CodingKey {
      case queued, prefilling, decoding, terminal
      case waitingMask = "waiting_mask"
      case waitingPrefix = "waiting_prefix"
      case waitingResources = "waiting_resources"
      case decodeBatches = "decode_batches"
    }
  }

  public struct LatencyWindow: Codable, Equatable {
    public var p50: Double?
    public var p95: Double?
    public var samples: Int?
  }

  public struct Batch: Codable, Equatable {
    public var valid: Bool?
    public var width: Int?
    public var inputTokens: Int?
    public var outputTokens: Int?
    public var wallMs: Double?
    public var tokensPerSecond: Double?
    /// Speculative decoding: how many tokens the drafter proposed for this
    /// batch, and how many were accepted. The ratio is the only visible
    /// cause of the per-batch rate spread — a batch that lands its whole
    /// draft emits far more tokens for the same wall time.
    public var draftedTokens: Int?
    public var acceptedDraftTokens: Int?
    public enum CodingKeys: String, CodingKey {
      case valid, width
      case inputTokens = "input_tokens"
      case outputTokens = "output_tokens"
      case wallMs = "wall_ms"
      case tokensPerSecond = "tokens_per_second"
      case draftedTokens = "drafted_tokens"
      case acceptedDraftTokens = "accepted_draft_tokens"
    }
  }

  public struct Metrics: Codable, Equatable {
    public init() {}
    public var ttftMs: LatencyWindow?
    public var itlMs: LatencyWindow?
    public var prefillInputTokens: UInt64?
    public var prefillWallMs: Double?
    public var prefillTokensPerSecond: Double?
    public var decodeOutputTokens: UInt64?
    public var decodeWallMs: Double?
    public var decodeTokensPerSecond: Double?
    public var draftAcceptanceRate: Double?
    public var draftedTokens: UInt64?
    public var acceptedDraftTokens: UInt64?
    public var capacityFailures: UInt64?
    public var metalFailures: UInt64?
    public var currentPrefillBatch: Batch?
    public var currentDecodeBatch: Batch?
    /// splash 1.6.0+: the first-token time split into where it went —
    /// `own_prefill`, `claim_wait`, `decode`, `other_prefill`, `rest`. Each is a
    /// window with more digits than `LatencyWindow` keeps, which Codable ignores.
    public var ttftPartsMs: [String: LatencyWindow]?
    public enum CodingKeys: String, CodingKey {
      case ttftMs = "ttft_ms"
      case itlMs = "itl_ms"
      case prefillInputTokens = "prefill_input_tokens"
      case prefillWallMs = "prefill_wall_ms"
      case prefillTokensPerSecond = "prefill_tokens_per_second"
      case decodeOutputTokens = "decode_output_tokens"
      case decodeWallMs = "decode_wall_ms"
      case decodeTokensPerSecond = "decode_tokens_per_second"
      case draftAcceptanceRate = "draft_acceptance_rate"
      case draftedTokens = "drafted_tokens"
      case acceptedDraftTokens = "accepted_draft_tokens"
      case capacityFailures = "capacity_failures"
      case metalFailures = "metal_failures"
      case currentPrefillBatch = "current_prefill_batch"
      case currentDecodeBatch = "current_decode_batch"
      case ttftPartsMs = "ttft_parts_ms"
    }
  }

  public struct Metal: Codable, Equatable {
    public var healthy: Bool?
    public var failureReason: String?
    public enum CodingKeys: String, CodingKey {
      case healthy
      case failureReason = "failure_reason"
    }
  }

  public struct Transport: Codable, Equatable {
    public var ready: Bool?
    public var pending: Int?
    public var recovering: Bool?
    public var restarts: Int?
    /// Server is serving its last snapshot instead of a fresh one: heavy GPU
    /// work blocks the refresh thread. Stale, not dead.
    public var statusStale: Bool?
    public var statusAgeMs: Double?
    public enum CodingKeys: String, CodingKey {
      case ready, pending, recovering, restarts
      case statusStale = "status_stale"
      case statusAgeMs = "status_age_ms"
    }
  }

  public struct MemoryActual: Codable, Equatable {
    public var currentBytes: UInt64?
    /// schema 6 `allocated_bytes`
    public var allocatedBytes: UInt64?
    /// schema 5 `dense_bytes`; removed in schema 6
    public var legacyDenseBytes: UInt64?
    public var peakBytes: UInt64?
    public enum CodingKeys: String, CodingKey {
      case currentBytes = "current_bytes"
      case allocatedBytes = "allocated_bytes"
      case legacyDenseBytes = "dense_bytes"
      case peakBytes = "peak_bytes"
    }
    public var denseBytes: UInt64? { allocatedBytes ?? legacyDenseBytes }
  }

  public struct Governor: Codable, Equatable {
    public var limitBytes: UInt64?
    public var headroomBytes: UInt64?
    public var hostAvailableBytes: UInt64?
    public var hostHeadroomBytes: UInt64?
    /// False when the host probe failed, in which case the host figures
    /// above are meaningless and must not be used to derive anything.
    public var hostMeasurementValid: Bool?
    public var deniedReservations: UInt64?
    public var growthAllowed: Bool?
    public var systemPressure: String?
    /// splash 1.3.2+: spare bytes on host and spare reserve bytes
    public var hostSpareBytes: UInt64?
    public var hostSpareReserveBytes: UInt64?
    /// schema 6 `charged_bytes`
    public var chargedBytes: UInt64?
    /// schema 5 `observed_resident_bytes`; removed in schema 6
    public var legacyObservedResidentBytes: UInt64?
    public enum CodingKeys: String, CodingKey {
      case limitBytes = "limit_bytes"
      case headroomBytes = "headroom_bytes"
      case hostAvailableBytes = "host_available_bytes"
      case hostHeadroomBytes = "host_headroom_bytes"
      case hostSpareBytes = "host_spare_bytes"
      case hostSpareReserveBytes = "host_spare_reserve_bytes"
      case hostMeasurementValid = "host_measurement_valid"
      case deniedReservations = "denied_reservations"
      case growthAllowed = "growth_allowed"
      case systemPressure = "system_pressure"
      case chargedBytes = "charged_bytes"
      case legacyObservedResidentBytes = "observed_resident_bytes"
    }
    /// What the governor counts against its budget, in either schema.
    public var observedResidentBytes: UInt64? { chargedBytes ?? legacyObservedResidentBytes }
  }

  /// Schema 6 replaced the placement-sparse KV buffers with ordinary shared
  /// extents reached through GPU-address page tables, so this section was
  /// rewritten wholesale: `blocks`, `pages_total`, `pages_free_resident`,
  /// `map_wait_*` and `unmap_*` no longer exist, `resident_backing_bytes`
  /// became `allocated_bytes`, and `pages_resident` became `pages_allocated`.
  /// The old map/unmap counters were BUG-1's only diagnostic — the mechanism
  /// they measured is gone, so that hypothesis can no longer be tested here.
  public struct KV: Codable, Equatable {
    public var blockTokens: Int?
    public var pagesActive: Int?
    public var pagesCache: Int?
    public var pagesFree: Int?
    /// schema 6 `allocated_bytes`
    public var allocatedBytes: UInt64?
    /// schema 5 `resident_backing_bytes`; removed in schema 6
    public var legacyResidentBackingBytes: UInt64?
    /// schema 6 `pages_allocated`
    public var pagesAllocated: Int?
    /// schema 5 `pages_resident`; removed in schema 6
    public var legacyPagesResident: Int?
    /// KV memory the engine could hand back. Successor to schema 5's
    /// `reclaimable_backing_bytes`; zero means the KV cache is clean, which
    /// is how BUG-11 proved the problem lived in `state`, not KV.
    public var reclaimableBytes: UInt64?
    /// splash 1.4.1+: Sliding-window KV telemetry for windowed layouts (e.g. Flint).
    public var window: Window?

    public struct Window: Codable, Equatable {
      public var windowPages: Int?
      public var trim: Bool?
      public var fullPages: Int?
      public var slimPages: Int?
      public var slimBytes: UInt64?
      public var pinnedBlocks: Int?
      /// splash 1.7.4+: window units held by windowed KV layouts.
      public var windowUnits: Int?
      public var trimmedPages: Int?
      public var upgrades: Int?
      public var refusedStates: Int?

      public enum CodingKeys: String, CodingKey {
        case windowPages = "window_pages"
        case trim
        case fullPages = "full_pages"
        case slimPages = "slim_pages"
        case slimBytes = "slim_bytes"
        case pinnedBlocks = "pinned_blocks"
        case windowUnits = "window_units"
        case trimmedPages = "trimmed_pages"
        case upgrades
        case refusedStates = "refused_states"
      }
    }

    public enum CodingKeys: String, CodingKey {
      case blockTokens = "block_tokens"
      case pagesActive = "pages_active"
      case pagesCache = "pages_cache"
      case pagesFree = "pages_free"
      case allocatedBytes = "allocated_bytes"
      case legacyResidentBackingBytes = "resident_backing_bytes"
      case pagesAllocated = "pages_allocated"
      case legacyPagesResident = "pages_resident"
      case reclaimableBytes = "reclaimable_bytes"
      case window
    }
    /// Backing memory the engine holds for KV, in either schema.
    public var residentBackingBytes: UInt64? { allocatedBytes ?? legacyResidentBackingBytes }
    /// KV pages the engine has allocated, in either schema.
    public var pagesResident: Int? { pagesAllocated ?? legacyPagesResident }
  }

  public struct Identity: Codable, Equatable {
    public struct Cache: Codable, Equatable {
      public var buildId: String?
      public var dtype: String?
      enum CodingKeys: String, CodingKey {
        case buildId = "build_id"
        case dtype
      }
    }
    public var cache: Cache?
  }

  /// Schema 6 dropped `hits` / `misses` and renamed `resident_bytes` to
  /// `allocated_bytes`. Note the semantic shift: allocated is a floor that
  /// stays put when the cache empties, resident tracked live content — so
  /// "how much does the cache hold" wants `bytes`, not either of these.
  public struct State: Codable, Equatable {
    public var entries: Int?
    public var bytes: UInt64?
    /// schema 6 `allocated_bytes`
    public var allocatedBytes: UInt64?
    /// schema 5 `resident_bytes`; removed in schema 6
    public var legacyResidentBytes: UInt64?
    public var evictions: Int?
    /// splash 1.3.1+: idle context windows telemetry counter.
    public var idleContextWindows: Int?
    public enum CodingKeys: String, CodingKey {
      case entries, bytes, evictions
      case allocatedBytes = "allocated_bytes"
      case legacyResidentBytes = "resident_bytes"
      case idleContextWindows = "idle_context_windows"
    }
    /// State-cache memory held, in either schema.
    public var residentBytes: UInt64? { allocatedBytes ?? legacyResidentBytes }
  }

  /// The `--max-cache-disk` SSD tier. Every key optional so an older release
  /// decodes this as nil rather than failing.
  public struct Disk: Codable, Equatable {
    /// The quota itself — the denominator, so saturation is meaningful.
    public var capacityBytes: UInt64?
    public var usedBytes: UInt64?
    public var kvBytes: UInt64?
    public var writtenBytes: UInt64?
    public var readBytes: UInt64?
    /// Pages moved to the tier, and how many it *refused* — that difference
    /// is what separates "the tier was never needed" from "the tier is
    /// full", which a used-bytes figure alone cannot show.
    public var kvDemotions: Int?
    public var kvDemotionsRefused: Int?
    public var kvDemotionFailures: Int?
    public var kvCopyFailures: Int?
    public var kvRestoreFailures: Int?
    /// splash 1.3.2+: dynamic disk limit and volume availability
    public var limitBytes: UInt64?
    public var volumeAvailableBytes: UInt64?
    public var writesGated: String?
    public var writeBudgetBytes: UInt64?
    /// splash 1.7.x+: streamed KV spill and streamed weight reads from disk.
    public var spilledKvReadBytes: UInt64?
    public var weightsReadBytes: UInt64?
    /// splash 1.7.x+: reason the requested SSD cache was disabled.
    public var offReason: String?
    /// splash 1.7.x+: persistent cache file integrity counters.
    public var damage: Damage?

    public struct Damage: Codable, Equatable {
      public var checksumFailures: Int?
      public var cutCopies: Int?
      public enum CodingKeys: String, CodingKey {
        case checksumFailures = "checksum_failures"
        case cutCopies = "cut_copies"
      }
    }

    public enum CodingKeys: String, CodingKey {
      case capacityBytes = "capacity_bytes"
      case usedBytes = "used_bytes"
      case kvBytes = "kv_bytes"
      case writtenBytes = "written_bytes"
      case readBytes = "read_bytes"
      case kvDemotions = "kv_demotions"
      case kvDemotionsRefused = "kv_demotions_refused"
      case kvDemotionFailures = "kv_demotion_failures"
      case kvCopyFailures = "kv_copy_failures"
      case kvRestoreFailures = "kv_restore_failures"
      case limitBytes = "limit_bytes"
      case volumeAvailableBytes = "volume_available_bytes"
      case writesGated = "writes_gated"
      case writeBudgetBytes = "write_budget_bytes"
      case spilledKvReadBytes = "spilled_kv_read_bytes"
      case weightsReadBytes = "weights_read_bytes"
      case offReason = "off_reason"
      case damage
    }

    /// Fraction of the quota in use. `used_bytes` is the tier's **whole**
    /// quota use — the quota is shared by states and KV, so it already
    /// includes the KV that `kv_bytes` reports. `kv_bytes` is a *share* of
    /// `used_bytes`, never a complement: adding the two double-counts the
    /// KV and is how the SSD tile once read 132.7% of a 16 GiB quota the
    /// server never exceeded. Nil when the quota is unknown, and nil when
    /// the tier is disabled (`capacity_bytes == 0`), so a disabled tier
    /// never reads as 0% of something.
    public var saturation: Double? {
      guard let capacity = capacityBytes, capacity > 0,
        let used = usedBytes
      else { return nil }
      return Double(used) / Double(capacity)
    }

    public var isWarning: Bool {
      let refused = kvDemotionsRefused ?? 0
      let demotions = kvDemotions ?? 0
      return (damage?.checksumFailures ?? 0) > 0
        || (damage?.cutCopies ?? 0) > 0
        || (kvDemotionFailures ?? 0) > 0
        || (kvCopyFailures ?? 0) > 0
        || (kvRestoreFailures ?? 0) > 0
        || (refused > 0 && Double(refused) / Double(demotions + refused) >= 0.1)
    }
  }

  /// Schema 6 dropped `lookups` and normalised the publication counters; the
  /// hit-rate denominator is no longer published, so the UI must not print a
  /// lookup count it can no longer obtain (see `DashboardView`'s cache tile).
  public struct Cache: Codable, Equatable {
    public var hits: Int?
    public var hitRate: Double?
    public var reusedTokens: UInt64?
    /// splash 1.3.2+: deduplicated KV tokens across sequences
    public var deduplicatedKvTokens: UInt64?
    /// splash 1.7.x+: prompt token reuse breakdown and disk-backed reuse.
    public var promptTokens: UInt64?
    public var reusedDiskTokens: UInt64?
    public var tokenHitRate: Double?
    public enum CodingKeys: String, CodingKey {
      case hits
      case hitRate = "hit_rate"
      case reusedTokens = "reused_tokens"
      case deduplicatedKvTokens = "deduplicated_kv_tokens"
      case promptTokens = "prompt_tokens"
      case reusedDiskTokens = "reused_disk_tokens"
      case tokenHitRate = "token_hit_rate"
    }
  }
}
