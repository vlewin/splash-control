import Foundation
import SplashControlKit
import Testing

@testable import SplashControl

// The bench's ANE extension: the provision decision (picker intent vs the
// saved value — only a real difference may touch the config, and only then
// may the restore re-spawn) and the stamp format a run carries per model.

@Test("ane provision: selection matches the config -> nothing changes")
func aneProvisionNoOp() {
  #expect(BenchmarkEngine.aneProvision(selectedOn: true, configuredDisableAne: false) == nil)
  #expect(BenchmarkEngine.aneProvision(selectedOn: false, configuredDisableAne: true) == nil)
}

@Test("ane provision: selection differs -> the value the run must use")
func aneProvisionChanges() {
  #expect(BenchmarkEngine.aneProvision(selectedOn: false, configuredDisableAne: false) == true)
  #expect(BenchmarkEngine.aneProvision(selectedOn: true, configuredDisableAne: true) == false)
}

@Test("ane summary: one word when the models agree, mixed when they do not")
func aneSummaryDerives() {
  func history(_ states: [String: String]?) -> BenchHistory {
    BenchHistory(
      finishedAt: Date(), plan: ["a"], longContextK: 32,
      results: [], prompts: [:], params: nil, aneStates: states)
  }
  #expect(history(["m1": "off", "m2": "off"]).aneSummary == "off")
  #expect(history(["m1": "split 41%", "m2": "split 55%"]).aneSummary == "split")
  #expect(history(["m1": "split 41%", "m2": "off"]).aneSummary == "mixed")
  #expect(history(nil).aneSummary == nil)
  #expect(history([:]).aneSummary == nil)
}

@Test("ane label: the stamp is the engine's verdict, share attached while splitting")
func aneLabelFormats() throws {
  func decode(_ json: String) throws -> StatusDTO.AneFfn {
    try JSONDecoder().decode(StatusDTO.AneFfn.self, from: Data(json.utf8))
  }
  #expect(try BenchmarkEngine.aneLabel(decode(#"{"state":"split","share":0.4117}"#)) == "split 41%")
  #expect(try BenchmarkEngine.aneLabel(decode(#"{"state":"off","share":0}"#)) == "off")
  #expect(try BenchmarkEngine.aneLabel(decode(#"{"state":"stopped"}"#)) == "stopped")
  #expect(try BenchmarkEngine.aneLabel(decode("{}")) == "unreported")
}

@Test("plan: when selected is nil, all installed are used and current goes last")
func planDefaultAllInstalledCurrentLast() {
  let installed = ["modelA", "modelB", "modelC"]
  let plan = BenchmarkEngine.plan(installed: installed, selected: nil, current: "modelB")
  #expect(plan == ["modelA", "modelC", "modelB"])
}

@Test("plan: when current is not in installed, installed order is preserved")
func planCurrentNotInInstalled() {
  let installed = ["modelA", "modelB"]
  let plan = BenchmarkEngine.plan(installed: installed, selected: nil, current: "modelC")
  #expect(plan == ["modelA", "modelB"])
}

@Test("plan: selective models with current among selected puts current last")
func planSelectiveWithCurrent() {
  let installed = ["modelA", "modelB", "modelC"]
  let selected: Set<String> = ["modelA", "modelB"]
  let plan = BenchmarkEngine.plan(installed: installed, selected: selected, current: "modelA")
  #expect(plan == ["modelB", "modelA"])
}

@Test("plan: selective single model not currently serving runs single model")
func planSelectiveSingleModelDifferentFromCurrent() {
  let installed = ["modelA", "modelB", "modelC"]
  let selected: Set<String> = ["modelA"]
  let plan = BenchmarkEngine.plan(installed: installed, selected: selected, current: "modelB")
  #expect(plan == ["modelA"])
}

@Test("plan: selective single model matching current runs single model")
func planSelectiveSingleModelMatchingCurrent() {
  let installed = ["modelA", "modelB", "modelC"]
  let selected: Set<String> = ["modelB"]
  let plan = BenchmarkEngine.plan(installed: installed, selected: selected, current: "modelB")
  #expect(plan == ["modelB"])
}

// MARK: - Per-point ANE states (multi-config runs)

@Test("ane state key: single-config runs keep the model key, points key on model|config")
func aneStateKeyRules() {
  // The pre-two-axis shape: the bare model, so old archives decode unchanged.
  #expect(BenchmarkEngine.aneStateKey(model: "m1", config: nil) == "m1")
  // A multi-config point: the verdict belongs to (model, config), because a
  // run varying ANE has no single verdict per model.
  #expect(
    BenchmarkEngine.aneStateKey(
      model: "m1", config: BenchConfig(longContextK: 64, aneEnabled: false))
      == "m1|64K · ane off")
}

@Test("per-point ane states round-trip the archive, and the summary still derives")
func aneStatesPerPointRoundTrip() throws {
  // Both key shapes in one run: the field is the same optional dictionary,
  // so nothing migrates — old model-keyed files decode as they always did
  // (the fixture test pins a whole old file), and the new per-point keys
  // ride the same encoding.
  let states = ["m1": "off", "m1|64K · ane on": "split 41%", "m2": "on"]
  let run = BenchHistory(
    finishedAt: Date(timeIntervalSinceReferenceDate: 100), plan: ["m1", "m2"],
    longContextK: 32, results: [], prompts: [:], params: nil, aneStates: states)
  let decoded = try JSONDecoder().decode(
    BenchHistory.self, from: JSONEncoder().encode(run))
  #expect(decoded.aneStates == states)
  // The summary reads over whatever keys the run carries: the verdicts
  // disagree, so the run reads mixed.
  #expect(decoded.aneSummary == "mixed")
}
