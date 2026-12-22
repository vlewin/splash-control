import Foundation
import SplashControlKit
import Testing

@testable import SplashControl

private func freshDefaults() -> UserDefaults {
  UserDefaults(suiteName: "MeasuredBudgetTests-\(UUID())")!
}

private let sample = MemoryBudget(
  physicalGiB: 48, gpuCeilingGiB: 36, modelFloorGiB: 12.5,
  floorMeasured: true, kvBytesPerToken: 2048)

@Test("MeasuredBudgets.key: order-independent")
func MeasuredBudgetsKeyOrderIndependent() {
  #expect(
    MeasuredBudgets.key(["--model": "a", "--kv-format": "q8"])
      == MeasuredBudgets.key(["--kv-format": "q8", "--model": "a"])
  )
  #expect(MeasuredBudgets.key(["--model": "a"]) != MeasuredBudgets.key(["--model": "b"]))
}

@Test("MeasuredBudgets: record + lookup round-trips the measured numbers")
func MeasuredBudgetsRoundTrip() {
  let d = freshDefaults()
  MeasuredBudgets.record(sample, flags: ["--model": "a"], d)
  let got = MeasuredBudgets.lookup(flags: ["--model": "a"], physicalGiB: 64, d)
  #expect(got == sample.copy(physicalGiB: 64))
  #expect(got?.kvBytesPerToken == 2048)
}

@Test("MeasuredBudgets: record ignores estimates")
func MeasuredBudgetsIgnoresEstimates() {
  let d = freshDefaults()
  let estimate = MemoryBudget(
    physicalGiB: 48, gpuCeilingGiB: 36, modelFloorGiB: 8,
    floorMeasured: false, kvBytesPerToken: nil)
  MeasuredBudgets.record(estimate, flags: ["--model": "a"], d)
  #expect(MeasuredBudgets.load(d).isEmpty)
}

@Test("MeasuredBudgets: lookup for an unknown combination is nil")
func MeasuredBudgetsUnknownCombo() {
  let d = freshDefaults()
  MeasuredBudgets.record(sample, flags: ["--model": "a"], d)
  #expect(MeasuredBudgets.lookup(flags: ["--model": "b"], physicalGiB: 48, d) == nil)
}

@Test("MeasuredBudgets: lookup is flagged measured and uses the given physicalGiB")
func MeasuredBudgetsLookupFlags() {
  let d = freshDefaults()
  MeasuredBudgets.record(sample, flags: [:], d)
  let got = MeasuredBudgets.lookup(flags: [:], physicalGiB: 128, d)
  #expect(got?.floorMeasured == true)
  #expect(got?.physicalGiB == 128)
}

extension MemoryBudget {
  fileprivate func copy(physicalGiB: Double) -> MemoryBudget {
    MemoryBudget(
      physicalGiB: physicalGiB, gpuCeilingGiB: gpuCeilingGiB,
      modelFloorGiB: modelFloorGiB, floorMeasured: floorMeasured,
      kvBytesPerToken: kvBytesPerToken)
  }
}

@Test func borrowedKeepsHostCeilingAndModelKV() {
  let d = UserDefaults(suiteName: "borrowed-\(UUID())")!
  let b = MemoryBudget(
    physicalGiB: 64, gpuCeilingGiB: 51.84, modelFloorGiB: 26.4, floorMeasured: true,
    kvBytesPerToken: 11040)
  MeasuredBudgets.record(b, flags: ["--model": "q4", "--kv-format": "int8"], d)
  let low = MeasuredBudgets.borrowed(
    flags: ["--model": "q4", "--kv-format": "int8", "--expert-memory": "16G"], d)
  #expect(low?.gpuCeilingGiB == 51.84)
  #expect(low?.kvBytesPerToken == 11040)
  let other = MeasuredBudgets.borrowed(flags: ["--model": "other"], d)
  #expect(other?.gpuCeilingGiB == 51.84)
  #expect(other?.kvBytesPerToken == nil)
}
