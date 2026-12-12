import Foundation
import SplashControlKit
import Testing

// Same fixture loader as StatusDTOTests.swift: `swift test` runs from the repo
// root, so the fixtures are addressed by a repo-relative path.
private func fixture(_ name: String) throws -> Data {
  let path = "Tests/Fixtures/\(name)"
  guard let data = FileManager.default.contents(atPath: path) else {
    throw MissingFixture(path: path)
  }
  return data
}

private struct MissingFixture: Error { let path: String }

@Test("1.8.0 memory_plan fixture decodes the new model and budget keys")
func memoryPlan180FixtureDecodes() throws {
  let s = try JSONDecoder().decode(StatusDTO.self, from: try fixture("memory_plan_1_8_0.json"))
  let model = s.memoryPlan?.model
  #expect(model?.maximumContextTokens == 262144)
  #expect(model?.kvPageTokens == 32)
  #expect(model?.kvPageBytes == 423936)
  let budget = s.memoryPlan?.budget
  #expect(budget?.hardBudgetBytes == 51539607552)
  #expect(budget?.recommendedWorkingSetBytes == 55662788608)
  #expect(budget?.minimumRequiredBytes == 42315114496)
  #expect(budget?.kvCapacityTokens == 696320)
  #expect(budget?.concurrentRequests == 4)
}

@Test("an older memory_plan decodes with the 1.8.0 keys nil")
func memoryPlanWithoutNewKeysDecodes() throws {
  let json = """
    {"schema_version": 8, "ready": true, "memory_plan": {
      "model": {"maximum_context_tokens": 131072},
      "budget": {"hard_budget_bytes": 8589934592}}}
    """
  let s = try JSONDecoder().decode(StatusDTO.self, from: Data(json.utf8))
  #expect(s.memoryPlan?.model?.kvPageBytes == nil)
  #expect(s.memoryPlan?.model?.kvPageTokens == nil)
  #expect(s.memoryPlan?.budget?.recommendedWorkingSetBytes == nil)
  #expect(s.memoryPlan?.budget?.minimumRequiredBytes == nil)
  #expect(s.memoryPlan?.budget?.kvCapacityTokens == nil)
  #expect(s.memoryPlan?.budget?.concurrentRequests == nil)
}
