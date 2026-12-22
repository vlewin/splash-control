import Foundation
import SplashControlKit
import Testing

@testable import SplashControl

// Two-axis archive compatibility: a BenchResult records the config it was
// measured under. Files written before the config axis must decode unchanged,
// new files must round-trip, and row identity must gain the config without
// changing the shape of pre-config ids.

private func fixture(_ name: String) throws -> Data {
  let path = "Tests/Fixtures/\(name)"
  guard let data = FileManager.default.contents(atPath: path) else {
    throw MissingFixture(path: path)
  }
  return data
}

private struct MissingFixture: Error { let path: String }

private func sampleConfig(powerMode: String = "balanced") -> BenchmarkParamKey {
  BenchmarkParamKey(
    plan: ["test-model-a"], longContextK: 32, visionMode: "none",
    kvFormat: "q8_0", maxMemory: "16G", maxCacheDisk: "8G",
    powerMode: powerMode, aneEnabled: true)
}

private func sampleResult(
  config: BenchmarkParamKey? = nil, promptID: String = "instruction"
) -> BenchResult {
  BenchResult(
    model: "test-model-a", promptID: promptID, effort: "low",
    config: config, order: 0, metrics: BenchMetrics(outputTps: 231.25))
}

@Test("pre-change archive decodes, with no config on any row")
func preChangeArchiveDecodes() throws {
  let archive = try JSONDecoder().decode(
    BenchArchive.self, from: fixture("bench_archive_preconfig.json"))
  #expect(archive.runs.count == 1)
  let run = try #require(archive.runs.first)
  #expect(run.results.count == 2)
  // The shape predates the config axis: every row decodes, none carries one.
  for result in run.results {
    #expect(result.config == nil)
  }
  #expect(run.results[0].id == "test-model-a|instruction")
  #expect(run.results[1].id == "test-model-b|long_ctx_32k")
  // The run-level keys that already existed keep decoding.
  #expect(run.params?.kvFormat == "q8_0")
  #expect(run.params?.aneEnabled == true)
  // A pre-config file carries no config set, so its key stays a single-config
  // key: nil, and `insert` treats it as the pre-two-axis shape.
  #expect(run.params?.configIds == nil)
  #expect(run.aneSummary == "mixed")
  #expect(run.results[0].metrics.outputTps == 231.25)
  #expect(run.results[1].metrics.error == "load timeout")
}

@Test("a result with a config round-trips through the archive")
func configRoundTrips() throws {
  let config = sampleConfig(powerMode: "balanced")
  let other = sampleConfig(powerMode: "performance")
  let run = BenchHistory(
    finishedAt: Date(timeIntervalSinceReferenceDate: 818_640_000),
    plan: ["test-model-a"], longContextK: 32,
    results: [sampleResult(config: config), sampleResult(config: other), sampleResult()],
    prompts: ["instruction": "Reply with one word."],
    params: config)
  let data = try JSONEncoder().encode(BenchArchive(runs: [run]))
  let decoded = try JSONDecoder().decode(BenchArchive.self, from: data)
  #expect(decoded.runs.count == 1)
  let results = try #require(decoded.runs.first?.results)
  #expect(results.count == 3)
  #expect(results[0].config == config)
  #expect(results[1].config == other)
  #expect(results[2].config == nil)
  #expect(results[0].model == "test-model-a")
  #expect(results[0].promptID == "instruction")
  #expect(results[0].effort == "low")
  #expect(results[0].metrics.outputTps == 231.25)
}

@Test("a config-less result encodes without the key, as before the change")
func configOmittedWhenNil() throws {
  let data = try JSONEncoder().encode(sampleResult())
  let object = try JSONSerialization.jsonObject(with: data)
  let dict = try #require(object as? [String: Any])
  #expect(dict["config"] == nil)
}

@Test("row id: unchanged without a config, unique per (model, config, scenario) with one")
func resultIdRules() {
  // No config: exactly the pre-change shape, byte for byte.
  #expect(sampleResult().id == "test-model-a|instruction")

  let config = sampleConfig(powerMode: "balanced")
  let other = sampleConfig(powerMode: "performance")

  // Same model + scenario, different config -> distinct rows.
  #expect(sampleResult(config: config).id != sampleResult(config: other).id)
  // Same (model, config, scenario) -> the same id, so a re-run replaces.
  #expect(sampleResult(config: config).id == sampleResult(config: config).id)
  // One config, different scenario -> still distinct.
  #expect(
    sampleResult(config: config).id
      != sampleResult(config: config, promptID: "code_gen").id)

  // The config's parameter id is part of the row id, after the old prefix.
  #expect(sampleResult(config: config).id.hasPrefix("test-model-a|instruction|"))
  #expect(sampleResult(config: config).id.contains(config.id))
}

@Test("a single-config param key encodes without the configIds key")
func paramsOmitConfigIdsWhenNil() throws {
  let data = try JSONEncoder().encode(sampleConfig())
  let dict = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
  #expect(dict["configIds"] == nil)
}

@Test("a multi-config run's label names the config set, not one context size")
func multiConfigLabelNamesTheConfigSet() {
  var params = sampleConfig()
  params.configIds = [
    BenchPreset(id: "pa", name: "A").id,
    BenchPreset(id: "pb", name: "B").id,
    BenchPreset(id: "pc", name: "C").id,
  ]
  #expect(params.label.contains("· 3 configs ·"))
  #expect(!params.label.contains("32K"))
  // A single-config key keeps naming its context size, byte for byte.
  #expect(sampleConfig().label.contains("· 32K ·"))
}

@Test("insert: multi-config runs key on their config set — no drop, no wrong merge")
func insertKeysMultiConfigRunsOnTheirConfigSet() throws {
  func run(_ configIds: [String]?, at seconds: TimeInterval) -> BenchHistory {
    var params = sampleConfig()
    params.configIds = configIds
    return BenchHistory(
      finishedAt: Date(timeIntervalSinceReferenceDate: seconds),
      plan: ["test-model-a"], longContextK: 32,
      results: [], prompts: [:], params: params)
  }
  // Two config sets that share every other run-level field — the case a
  // single `params` comparison cannot tell apart.
  let setA = ["pa", "pb"]
  let setB = ["pc", "pd"]

  var archive = BenchArchive()
  archive.insert(run(setA, at: 100))
  // A different config set is a different experiment: kept beside, not merged.
  archive.insert(run(setB, at: 200))
  #expect(archive.runs.count == 2)
  // A single-config run of the same base settings is neither of those: it
  // must not replace a multi-config run, nor merge with one.
  archive.insert(run(nil, at: 300))
  #expect(archive.runs.count == 3)
  // Re-running the same config set replaces its own entry, as ever.
  archive.insert(run(setA, at: 400))
  #expect(archive.runs.count == 3)
  #expect(archive.runs.first?.finishedAt == Date(timeIntervalSinceReferenceDate: 400))
}

@Test("a row's preset stamps round-trip, and the config id carries the preset id")
func presetStampRoundTrips() throws {
  var config = sampleConfig()
  config.preset = BenchPreset(id: "abc-123", name: "loop on")
  let result = sampleResult(config: config)
  // The row id gains the preset's id: two rows of one model and scenario
  // measured under different presets stay distinct.
  #expect(result.id.contains("abc-123"))
  let decoded = try JSONDecoder().decode(
    BenchResult.self, from: JSONEncoder().encode(result))
  #expect(decoded.config == config)
  #expect(decoded.config?.preset == config.preset)
}

@Test("an interim stamp without a preset key decodes as preset-less")
func interimStampDecodesTolerantly() throws {
  // The interim wrong-implementation stamps were never released, but a file
  // carrying that shape (a `config` key with no `preset` inside) must still
  // decode rather than throw: the knob it varied reads as absent.
  let json = """
    {"model":"m1","promptID":"instruction","effort":"low","order":0,
     "metrics":{"outputTps":1},
     "config":{"plan":["m1"],"longContextK":32,"visionMode":"none","kvFormat":"q8_0",
     "maxMemory":"auto","maxCacheDisk":"off","powerMode":"balanced","aneEnabled":true}}
    """
  let result = try JSONDecoder().decode(BenchResult.self, from: Data(json.utf8))
  #expect(result.config?.preset == nil)
  #expect(result.config?.configIds == nil)
  // The label falls back to the run-wide knobs the stamp carries, so an
  // interim file still reads as something.
  #expect(result.config?.configLabel == "32K · ane on")
}