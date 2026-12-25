import Foundation
import SplashControlKit
import Testing

// Decode guards for the schema-mirror DTOs. Every field is optional by
// contract, so a renamed or misspelled CodingKeys entry decodes to nil in
// silence — these pin the wire contract the way check_core.sh does.
//
// `swift test` needs a Swift 6.x toolchain that ships the Testing module
// (`brew install swift`); Apple's Command Line Tools do not.

private func fixture(_ name: String) throws -> Data {
  let path = "Tests/Fixtures/\(name)"
  guard let data = FileManager.default.contents(atPath: path) else {
    throw MissingFixture(path: path)
  }
  return data
}

private struct MissingFixture: Error { let path: String }

@Test("status fixture decodes the full schema")
func statusFixtureDecodes() throws {
  let s = try JSONDecoder().decode(StatusDTO.self, from: try fixture("status_schema6.json"))
  #expect(s.ready == true)
  #expect(s.maximumContextTokens == 131072)
  #expect(s.memoryPressure == "normal")
  // 1.2.x regression baseline: keys added after this capture must decode nil.
  #expect(s.weights == nil)
  #expect(s.aneFfn == nil)
  // The admission marks predate 1.3.0 (on the wire since 1.2.0).
  #expect(s.admission?.heldBehindRefusal != nil)
  #expect(s.admission?.restoring != nil)
}

@Test("1.3.0 fixture decodes the ane_ffn and admission additions")
func status130FixtureDecodes() throws {
  let s = try JSONDecoder().decode(StatusDTO.self, from: try fixture("status_schema6_1_3_0.json"))
  #expect(s.ready == true)
  // Shape pins, not values: a recapture on another machine may differ.
  #expect(s.weights != nil)
  #expect(s.aneFfn?.state != nil)
  #expect(s.aneFfn?.share != nil)
  #expect(s.aneFfn?.minimumRows != nil)
  #expect(s.aneFfn?.reason != nil)
  #expect(s.aneFfn?.splitCommands != nil)
  #expect(s.aneFfn?.reruns != nil)
  #expect(s.aneFfn?.aneMs != nil)
  #expect(s.aneFfn?.evaluations != nil)
  #expect(s.admission?.heldBehindRefusal != nil)
  #expect(s.admission?.restoring != nil)
}

@Test("1.3.1 fixture decodes thermal_state, restore_failures, and idle_context_windows")
func status131FixtureDecodes() throws {
  let s = try JSONDecoder().decode(StatusDTO.self, from: try fixture("status_schema6_1_3_1.json"))
  #expect(s.ready == true)
  #expect(s.thermalState == "fair")
  #expect(s.weights?.restoreFailures == 1)
  #expect(s.state?.idleContextWindows == 3)
}

@Test("1.3.2 fixture decodes active_requests, weights.restoring, state_format, and disk/cache additions")
func status132FixtureDecodes() throws {
  let s = try JSONDecoder().decode(StatusDTO.self, from: try fixture("status_schema6_1_3_2.json"))
  #expect(s.ready == true)
  #expect(s.weights?.restoring == true)
  #expect(s.memoryPlan?.model?.stateFormat == "bf16")
  #expect(s.memoryGovernor?.hostSpareBytes == 1073741824)
  #expect(s.memoryGovernor?.hostSpareReserveBytes == 536870912)
  #expect(s.disk?.limitBytes == 34359738368)
  #expect(s.disk?.volumeAvailableBytes == 197568491520)
  #expect(s.disk?.writesGated == "no")
  #expect(s.cache?.deduplicatedKvTokens == 1024)
  #expect(s.activeRequests?.count == 1)
  let req = try #require(s.activeRequests?.first)
  #expect(req.id == 101)
  #expect(req.phase == "prefill")
  #expect(req.promptTokens == 16384)
  #expect(req.promptProcessed == 4096)
  #expect(req.generatedTokens == 0)
  #expect(req.maxNewTokens == 1024)
  #expect(req.ageMs == 1250.0)
}

@Test("renamed key decodes to nil, not garbage")
func renamedKeyDecodesToNil() throws {
  let json = #"{"ready":true,"max_context_tokens":99999}"#
  let s = try JSONDecoder().decode(StatusDTO.self, from: Data(json.utf8))
  #expect(s.ready == true)
  #expect(s.maximumContextTokens == nil)
}

@Test("completion fixture decodes usage, timings and finish")
func completionFixtureDecodes() throws {
  let reply = try JSONDecoder().decode(
    SplashClient.Completion.self, from: try fixture("bench_reply.json"))
  #expect((reply.usage?.promptTokens ?? 0) > 0)
  #expect(reply.choices?.first?.finishReason == "stop")
  #expect(reply.error?.message == nil)
}

@Test("memory release reply decodes correctly")
func memoryReleaseReplyDecodes() throws {
  let json = #"{"released":true,"weights":{"idle_release_seconds":1800,"released":true,"restoring":false,"restores":1,"restore_failures":0}}"#
  let res = try JSONDecoder().decode(SplashClient.MemoryReleaseResult.self, from: Data(json.utf8))
  #expect(res.released == true)
  #expect(res.weights?.released == true)
  #expect(res.weights?.idleReleaseSeconds == 1800)
}

@Test("1.4.0 fixture decodes the streamed-expert store")
func status140FixtureDecodes() throws {
  let s = try JSONDecoder().decode(StatusDTO.self, from: try fixture("status_schema6_1_4_0.json"))
  #expect(s.ready == true)
  // Shape pins, not values: a recapture on another machine may differ.
  #expect(s.streamedExperts?.arenaBytes != nil)
  #expect(s.streamedExperts?.slots != nil)
  #expect(s.streamedExperts?.experts != nil)
  // The 1.5.0 key must read nil on a server that predates it.
  #expect(s.reasoningSwitch == nil)
}

@Test("1.5.0 fixture decodes the newly mirrored sections")
func status150FixtureDecodes() throws {
  let s = try JSONDecoder().decode(StatusDTO.self, from: try fixture("status_schema6_1_5_0.json"))
  #expect(s.ready == true)
  #expect(s.verifyRows != nil)
  #expect(s.reasoningSwitch != nil)
  #expect(s.memoryAudit?.valid != nil)
  #expect(s.memoryAudit?.categorizedBytes != nil)
  #expect(s.modelTiming?.prefill?.totalGpuMs != nil)
  #expect(s.modelTiming?.decode?.lastWallMs != nil)
  #expect(s.warmup?.decodeB1 != nil)
  #expect(s.warmup?.compositeStateRestore != nil)
  #expect(s.warmup?.memoryLimitedSteps != nil)
  #expect(s.draftContext?.avoidedRows != nil)
  #expect(s.streamedTable?.cacheCapacityRows != nil)
  #expect(s.streamedTable?.prefill?.hitRate != nil)
  #expect(s.kvSpill?.quota?.activeLimitBytes != nil)
  #expect(s.kvSpill?.requests?.refused != nil)
}

@Test("1.6.0 fixture decodes schema 8 and the ttft_parts_ms split")
func status160FixtureDecodes() throws {
  let s = try JSONDecoder().decode(StatusDTO.self, from: try fixture("status_schema8_1_6_0.json"))
  #expect(s.ready == true)
  #expect(s.maximumContextTokens == 262144)
  #expect(s.memoryPlan?.model?.stateFormat == "fp32")
  #expect(s.verifyRows == "auto")
  let parts = try #require(s.metrics?.ttftPartsMs)
  #expect(parts["own_prefill"]?.samples != nil)
  #expect(parts["claim_wait"] != nil)
  #expect(parts["other_prefill"] != nil)
  #expect(parts["rest"] != nil)
}

@Test("1.6.1 capture decodes on the schema-8 DTO")
func status161FixtureDecodes() throws {
  let s = try JSONDecoder().decode(StatusDTO.self, from: try fixture("status_schema8_1_6_1.json"))
  #expect(s.ready == true)
  #expect(s.kvSpill?.spillMoves != nil)
  #expect(s.warmup?.prefill2048 == true)
  #expect(s.reasoningSwitch != nil)
}

@Test("1.7.0 capture decodes on the schema-8 DTO")
func status170FixtureDecodes() throws {
  let s = try JSONDecoder().decode(StatusDTO.self, from: try fixture("status_schema8_1_7_0.json"))
  #expect(s.ready == true)
  #expect(s.reasoningSwitch != nil)
  // unit_wait is the sixth ttft part; the split is a string-keyed window map,
  // so a new part decodes without a DTO change.
  let parts = try #require(s.metrics?.ttftPartsMs)
  #expect(parts["unit_wait"]?.samples != nil)
  #expect(parts["own_prefill"] != nil)
}

@Test("1.4.1 windowed layout decodes kv.window")
func status141WindowDecodes() throws {
  let json = """
    {
      "ready": true,
      "kv": {
        "block_tokens": 32,
        "pages_allocated": 512,
        "allocated_bytes": 170393600,
        "window": {
          "window_pages": 128,
          "trim": true,
          "full_pages": 128,
          "slim_pages": 384,
          "slim_bytes": 1073741824,
          "pinned_blocks": 4,
          "trimmed_pages": 512,
          "upgrades": 2,
          "refused_states": 0
        }
      }
    }
    """
  let s = try JSONDecoder().decode(StatusDTO.self, from: Data(json.utf8))
  #expect(s.ready == true)
  #expect(s.kv?.window?.windowPages == 128)
  #expect(s.kv?.window?.trim == true)
  #expect(s.kv?.window?.fullPages == 128)
  #expect(s.kv?.window?.slimPages == 384)
  #expect(s.kv?.window?.slimBytes == 1073741824)
  #expect(s.kv?.window?.pinnedBlocks == 4)
  #expect(s.kv?.window?.trimmedPages == 512)
  #expect(s.kv?.window?.upgrades == 2)
  #expect(s.kv?.window?.refusedStates == 0)
}

@Test("1.7.5 windowed layout and additive telemetry decode cleanly")
func status175WindowAndTelemetryDecode() throws {
  let json = """
    {
      "ready": true,
      "kv": {
        "window": {
          "window_pages": 64,
          "pinned_blocks": 3,
          "window_units": 4,
          "upgrades": 1,
          "refused_states": 0
        }
      },
      "requests": { "submitted": 10, "completed": 9, "failed": 0, "timed_out": 1 },
      "admission": { "waiting": 1, "stalled_wait_ms": 1500.0 },
      "cache": {
        "reused_tokens": 50000,
        "prompt_tokens": 60000,
        "reused_disk_tokens": 12000,
        "token_hit_rate": 0.8333
      },
      "disk": {
        "spilled_kv_read_bytes": 1024,
        "weights_read_bytes": 2048,
        "off_reason": "tier_off",
        "damage": { "checksum_failures": 1, "cut_copies": 2 }
      }
    }
    """
  let s = try JSONDecoder().decode(StatusDTO.self, from: Data(json.utf8))
  #expect(s.kv?.window?.windowUnits == 4)
  #expect(s.kv?.window?.slimBytes == nil)
  #expect(s.requests?.timedOut == 1)
  #expect(s.admission?.stalledWaitMs == 1500.0)
  #expect(s.cache?.tokenHitRate == 0.8333)
  #expect(s.cache?.reusedDiskTokens == 12000)
  #expect(s.disk?.weightsReadBytes == 2048)
  #expect(s.disk?.spilledKvReadBytes == 1024)
  #expect(s.disk?.offReason == "tier_off")
  #expect(s.disk?.damage?.checksumFailures == 1)
  #expect(s.disk?.damage?.cutCopies == 2)
}

@Test("1.7.5 fixture decodes on the schema-8 DTO")
func status175FixtureDecodes() throws {
  let s = try JSONDecoder().decode(StatusDTO.self, from: try fixture("status_schema8_1_7_5.json"))
  #expect(s.ready == true)
  #expect(s.requests?.timedOut != nil)
  #expect(s.admission?.stalledWaitMs != nil)
  #expect(s.cache?.tokenHitRate != nil)
  #expect(s.cache?.reusedDiskTokens != nil)
  #expect(s.disk?.weightsReadBytes != nil)
  #expect(s.disk?.spilledKvReadBytes != nil)
}

@Test("1.7.7 fixture decodes on the schema-8 DTO")
func status177FixtureDecodes() throws {
  let s = try JSONDecoder().decode(StatusDTO.self, from: try fixture("status_schema8_1_7_7.json"))
  #expect(s.ready == true)
  #expect(s.kvSpill != nil)
  #expect(s.requests?.timedOut != nil)
  #expect(s.cache?.tokenHitRate != nil)
}

@Test("1.8.1 fixture decodes gpu_share, strict_thinking, images and the stage counters")
func status181FixtureDecodes() throws {
  let s = try JSONDecoder().decode(StatusDTO.self, from: try fixture("status_schema8_1_8_1.json"))
  #expect(s.gpuShare?.percent != nil)
  #expect(s.gpuShare?.pausedMs != nil)
  #expect(s.strictThinking?.mode != nil)
  #expect(s.strictThinking?.thinkingOpenAtLength != nil)
  #expect(s.images?.pixelsRequested != nil)
  #expect(s.streamedTable?.decode?.readStages != nil)
  #expect(s.streamedTable?.decode?.cachedReadRows != nil)
  // This capture ran with the file cache off: null decodes nil, never an error.
  #expect(s.streamedTable?.fileCache == nil)
}

@Test("1.8.2 fixture decodes on the same schema-8 DTO")
func status182FixtureDecodes() throws {
  let s = try JSONDecoder().decode(StatusDTO.self, from: try fixture("status_schema8_1_8_2.json"))
  #expect(s.ready == true)
  #expect(s.gpuShare?.percent != nil)
  #expect(s.strictThinking?.mode != nil)
}

@Test("1.7.7 fixture leaves the 1.8.1 keys nil")
func status177FixtureHasNo181Keys() throws {
  let s = try JSONDecoder().decode(StatusDTO.self, from: try fixture("status_schema8_1_7_7.json"))
  #expect(s.gpuShare == nil)
  #expect(s.strictThinking == nil)
  // The images group predates 1.8.1 (this capture has it); pixels_requested is new.
  #expect(s.images?.pixelsRequested == nil)
  #expect(s.streamedTable?.decode?.readStages == nil)
}

@Test("1.9.0 fixture decodes on the schema-8 DTO")
func status190FixtureDecodes() throws {
  let s = try JSONDecoder().decode(StatusDTO.self, from: try fixture("status_schema8_1_9_0.json"))
  #expect(s.ready == true)
  #expect(s.scheduler?.decodeBatches != nil)
  // Table-driven in Status.cpp, so a per-literal grep reads it as gone; it is not.
  #expect(s.warmup?.memoryLimitedSteps != nil)
  #expect(s.streamedTable?.fileCache == nil)
}

@Test("1.9.2 fixture decodes on schema 9 and keeps the counters the speeds need")
func status192FixtureDecodes() throws {
  let s = try JSONDecoder().decode(StatusDTO.self, from: try fixture("status_schema9_1_9_2.json"))
  #expect(s.ready == true)
  #expect(s.metrics?.decodeOutputTokens != nil)
  #expect(s.metrics?.decodeWallMs != nil)
  #expect(s.metrics?.prefillInputTokens != nil)
  #expect(s.metrics?.prefillWallMs != nil)
  #expect(s.metrics?.draftedTokens != nil)
  #expect(s.metrics?.acceptedDraftTokens != nil)
}

@Test("draft acceptance is the growth between two polls, nil without drafts or after a restart")
func draftAcceptanceBetweenPolls() {
  func metrics(_ drafted: UInt64?, _ accepted: UInt64?) -> StatusDTO.Metrics {
    var m = StatusDTO.Metrics()
    m.draftedTokens = drafted
    m.acceptedDraftTokens = accepted
    return m
  }
  #expect(metrics(300, 90).draftAcceptance(since: metrics(100, 20)) == 0.35)
  #expect(metrics(300, 20).draftAcceptance(since: metrics(100, 20)) == 0)
  #expect(metrics(100, 20).draftAcceptance(since: metrics(100, 20)) == nil)
  #expect(metrics(10, 2).draftAcceptance(since: metrics(100, 20)) == nil)
  #expect(metrics(300, 90).draftAcceptance(since: metrics(nil, nil)) == nil)
}

@Test("a non-null streamed_table.file_cache decodes its four counters")
func fileCacheDecodesWhenPresent() throws {
  // Wire shape from runtime/model/WeightSource.hpp: `cached` is a bool.
  // Decoding it as UInt64 throws and loses the whole /status payload (issue #97).
  let json =
    #"{"streamed_table":{"file_cache":{"bytes":12800286720,"cached":true,"samples":1235,"drops":0}}}"#
  let s = try JSONDecoder().decode(StatusDTO.self, from: Data(json.utf8))
  #expect(s.streamedTable?.fileCache?.bytes == 12800286720)
  #expect(s.streamedTable?.fileCache?.cached == true)
  #expect(s.streamedTable?.fileCache?.samples == 1235)
  #expect(s.streamedTable?.fileCache?.drops == 0)
}
