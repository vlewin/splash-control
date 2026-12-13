import Foundation
import SplashControlKit
import Testing

@testable import SplashControl

// Measured from the live server (splash /status memory_plan), in bytes.
private let physical = 68_719_476_736
private let ceiling = 55_662_788_608
private let floor = 42_315_114_496
private let gib = 1_073_741_824.0

private let budget64 = MemoryBudget(
  physicalGiB: Double(physical) / gib,
  gpuCeilingGiB: Double(ceiling) / gib,
  modelFloorGiB: Double(floor) / gib,
  floorMeasured: true,
  kvBytesPerToken: 423_936.0 / 32.0
)

@Test("budget is physical minus the free margin, capped at the ceiling")
func BudgetKeepsFree() {
  #expect(budget64.budgetGiB(keepFree: 16) == 48)
  #expect(budget64.budgetGiB(keepFree: 8) == Double(ceiling) / gib)
  #expect(budget64.budgetGiB(keepFree: 70) == 0)
}

@Test("fits is true only at or above the model floor")
func FitsAgainstFloor() {
  #expect(budget64.fits(budget: 48))
  #expect(!budget64.fits(budget: 36))
  #expect(budget64.isDimmed(keepFree: 30))
  #expect(!budget64.isDimmed(keepFree: 16))
}

@Test("KV is what is left after the floor, and its token count needs a page size")
func KvHeadroom() {
  let left = budget64.kvGiB(budget: 48)
  #expect(left == 48 - Double(floor) / gib)
  #expect(budget64.kvGiB(budget: 30) == 0)

  let expectedTokens = (48 - Double(floor) / gib) * gib / 13_248.0
  #expect(budget64.kvTokens(budget: 48) == Int(expectedTokens))
  #expect(
    abs(Double(budget64.kvTokens(budget: 48)!) - expectedTokens) < expectedTokens * 0.05
  )
  #expect(budget64.kvTokens(budget: 30) == 0)

  let unknown = MemoryBudget(
    physicalGiB: 64,
    gpuCeilingGiB: 51.84,
    modelFloorGiB: 39.41,
    floorMeasured: false,
    kvBytesPerToken: nil
  )
  #expect(unknown.kvTokens(budget: 48) == nil)
}

@Test("snap points for a 64 GiB machine start at the ceiling gap, end at half RAM")
func SnapPoints() {
  let points = budget64.snapPoints()
  #expect(points.count >= 1 && points.count <= 7)
  #expect(points.sorted() == points)
  #expect(points.first! >= 64 - Double(ceiling) / gib)
  #expect(points.last! <= 32)

  let small = MemoryBudget(
    physicalGiB: 16,
    gpuCeilingGiB: 12,
    modelFloorGiB: 8,
    floorMeasured: false,
    kvBytesPerToken: nil
  )
  #expect(small.snapPoints() == [4, 6, 8])
}

private func plan(_ json: String) throws -> StatusDTO.MemoryPlan {
  try JSONDecoder().decode(StatusDTO.MemoryPlan.self, from: Data(json.utf8))
}

@Test("measured mirrors the plan; missing working set means no budget")
func MeasuredFromPlan() throws {
  let m = MemoryBudget.measured(
    try plan(
      """
      {"device": {"device_name": "M3 Max", "physical_memory_bytes": 68719476736},
       "model": {"model_name": "Qwen3.8-27B", "kv_page_bytes": 423936, "kv_page_tokens": 32},
       "budget": {"recommended_working_set_bytes": 55662788608, "minimum_required_bytes": 42315114496}}
      """
    )
  )
  #expect(m?.physicalGiB == 64)
  #expect(m?.gpuCeilingGiB == Double(ceiling) / gib)
  #expect(m?.modelFloorGiB == Double(floor) / gib)
  #expect(m?.floorMeasured == true)
  #expect(m?.kvBytesPerToken == 13_248)

  let noCeiling = try plan(
    #"{"device": {"physical_memory_bytes": 68719476736}, "budget": {"minimum_required_bytes": 42315114496}}"#
  )
  #expect(MemoryBudget.measured(noCeiling) == nil)

  let noFloor = try plan(
    #"{"device": {"physical_memory_bytes": 68719476736}, "budget": {"recommended_working_set_bytes": 55662788608}}"#
  )
  #expect(MemoryBudget.measured(noFloor) == nil)
}

@Test("demand is lanes x context x bytes per token, lanes below 1 counted as 1")
func DemandGiB() {
  let demand = budget64.demandGiB(lanes: 4, contextTokens: 131_072)!
  #expect(abs(demand - 6.47) < 0.05)
  #expect(budget64.demandGiB(lanes: 0, contextTokens: 131_072) == budget64.demandGiB(lanes: 1, contextTokens: 131_072))
  #expect(budget64.demandGiB(lanes: -3, contextTokens: 131_072) == budget64.demandGiB(lanes: 1, contextTokens: 131_072))
}

@Test("verdict: fits in RAM, spills to SSD, or exceeds the SSD cache")
func Verdict() {
  // The GiB in any non-unknown verdict: spare, spill, or overflow.
  func gigabytes(_ v: Verdict) -> Double? {
    switch v {
    case let .fitsInRAM(x): return x
    case let .spills(x): return x
    case let .exceedsSSD(x): return x
    case .unknown: return nil
    }
  }

  let spare = gigabytes(budget64.verdict(budget: 48, lanes: 4, contextTokens: 131_072, ssdCacheGiB: 48))!
  #expect(abs(spare - 2.1) < 0.1)
  let spill = gigabytes(budget64.verdict(budget: 48, lanes: 4, contextTokens: 262_144, ssdCacheGiB: 48))!
  #expect(abs(spill - 4.35) < 0.1)
  let over = gigabytes(budget64.verdict(budget: 48, lanes: 4, contextTokens: 262_144, ssdCacheGiB: 1))!
  #expect(abs(over - 3.35) < 0.1)

  let unknown = MemoryBudget(
    physicalGiB: 64,
    gpuCeilingGiB: 51.84,
    modelFloorGiB: 39.41,
    floorMeasured: false,
    kvBytesPerToken: nil
  )
  #expect(unknown.demandGiB(lanes: 4, contextTokens: 131_072) == nil)
  #expect(unknown.verdict(budget: 48, lanes: 4, contextTokens: 131_072, ssdCacheGiB: 48) == .unknown)
}

@Test func autoSSDCacheFollowsFreeSpace() {
  #expect(MemoryBudget.autoSSDCacheGiB(freeGiB: 131, volumeGiB: 926) == 30.25)
  #expect(MemoryBudget.autoSSDCacheGiB(freeGiB: 500, volumeGiB: 926) == 32)
  #expect(MemoryBudget.autoSSDCacheGiB(freeGiB: 8, volumeGiB: 926) == 0)
  #expect(MemoryBudget.autoSSDCacheGiB(freeGiB: 45, volumeGiB: 100) == 10)
}

@Test func modelQuantTag() {
  #expect(ModelPreset.quant(for: "ukisai/Swift-Qwen4-35B-A3B-GGUF:Q4_K_XL") == "Q4_K_XL")
  #expect(ModelPreset.quant(for: "org/repo") == nil)
  #expect(ModelPreset.quant(for: "org/repo:") == nil)
}
