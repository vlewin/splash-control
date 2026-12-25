import Foundation
import SplashControlKit
import Testing

@testable import SplashControlKit

// Every test names the wrong behaviour that makes it fail.

@Test func thermalLevelRejectsValuesOutsideZeroThroughFour() {
  #expect(HeatReading.thermalPressureLevel(nil) == nil)
  #expect(HeatReading.thermalPressureLevel(-1) == nil)
  #expect(HeatReading.thermalPressureLevel(5) == nil)
  #expect(HeatReading.thermalPressureLevel(99) == nil)
  for level in 0...4 {
    #expect(HeatReading.thermalPressureLevel(level) == level)
  }
}

@Test func byteDecodingReturnsNilForUnknownTypesAndWrongSizes() {
  // A wrong size or an unknown type must be "no value", never a guess.
  #expect(HeatReading.decode([1, 2, 3, 4], type: "flt ") != nil)
  #expect(HeatReading.decode([1, 2], type: "ui16 ") == 258.0)
  #expect(HeatReading.decode([0xFF], type: "ui8 ") == 255.0)
  #expect(HeatReading.decode([0, 0, 0, 1], type: "ui32 ") == 1.0)  // big-endian
  #expect(HeatReading.decode([1, 2, 3], type: "ui12 ") == nil)  // not a byte size
  #expect(HeatReading.decode([UInt8](repeating: 0, count: 16), type: "ui128 ") == nil)  // beyond 64 bit
  #expect(HeatReading.decode([1, 2, 3, 4], type: "chr ") == nil)  // unknown type
  // 0x0102030405060708 = 72623859790382856, beyond Double's exact integers.
  let wide = HeatReading.decode([1, 2, 3, 4, 5, 6, 7, 8], type: "ui64 ")
  #expect(wide != nil && abs(wide! - 72_623_859_790_382_856) / 72_623_859_790_382_856 < 1e-12)
}

@Test func floatDecodingReadsLittleEndianBytes() {
  let bytes = withUnsafeBytes(of: Float(36.5)) { Array($0) }  // native order = little-endian
  #expect(HeatReading.decode(bytes, type: "flt ") == 36.5)
}

@Test func temperatureMeanDropsOutOfRangeAndNonNumericValues() {
  // 5 °C, 200 °C and NaN are sensor faults, not temperatures.
  #expect(HeatReading.meanTemperature([5, 200, .nan, 40, 50]) == 45)
  #expect(HeatReading.meanTemperature([5, 200, .nan]) == nil)
  #expect(HeatReading.meanTemperature([]) == nil)
  #expect(HeatReading.isValidTemperature(10) == false)  // "above 10"
  #expect(HeatReading.isValidTemperature(130) == false)  // "below 130"
  #expect(HeatReading.isValidTemperature(10.1) == true)
  #expect(HeatReading.isValidTemperature(129.9) == true)
}

@Test func fanPercentTreatsZeroRpmAsRealAndZeroMaxAsNoAnswer() {
  #expect(HeatReading.fanPercent(actual: 0, max: 2000) == 0)  // "Off" is a reading
  #expect(HeatReading.fanPercent(actual: 1000, max: 2000) == 50)
  #expect(HeatReading.fanPercent(actual: 3000, max: 2000) == 100)  // clamped
  #expect(HeatReading.fanPercent(actual: 1000, max: 0) == nil)  // divide by zero
  #expect(HeatReading.fanPercent(actual: nil, max: 2000) == nil)
  #expect(HeatReading.fanPercent(actual: 1000, max: nil) == nil)
  #expect(HeatReading.fanPercent(actuals: [], maxes: []) == nil)  // no fans
  #expect(HeatReading.fanPercent(actuals: [0, 1000], maxes: [2000, 2000]) == 25)
  // A fan without a maximum does not silently drop its partner.
  #expect(HeatReading.fanPercent(actuals: [1000], maxes: []) == nil)
}

@Test func fanMaximumKeyReplacesTheEndingInsteadOfAppending() {
  #expect(HeatReading.fanMaximumKey(forActual: "F0Ac") == "F0Mx")  // not "F0AcMx"
  #expect(HeatReading.fanMaximumKey(forActual: "F1Ac") == "F1Mx")
  #expect(HeatReading.fanMaximumKey(forActual: "FNum") == nil)
}

@Test func modelGpuPercentIsNilOnFirstPollGapAndCounterReset() {
  #expect(
    HeatReading.modelGpuPercent(
      prefillMs: 10, decodeMs: 20, previous: nil, intervalSeconds: 1) == nil)  // first poll
  #expect(
    HeatReading.modelGpuPercent(
      prefillMs: 10, decodeMs: 20, previous: (prefill: 20, decode: 0), intervalSeconds: 1)
      == nil)  // counters went back (server restart)
  #expect(
    HeatReading.modelGpuPercent(
      prefillMs: 10, decodeMs: 20, previous: (prefill: 0, decode: 0), intervalSeconds: 0)
      == nil)  // zero gap
  #expect(
    HeatReading.modelGpuPercent(
      prefillMs: 10, decodeMs: 20, previous: (prefill: 0, decode: 0), intervalSeconds: -1)
      == nil)  // time went back
  #expect(
    HeatReading.modelGpuPercent(
      prefillMs: 10, decodeMs: 20, previous: (prefill: 0, decode: 0), intervalSeconds: 31)
      == nil)  // gap longer than the chart break
  #expect(
    HeatReading.modelGpuPercent(
      prefillMs: nil, decodeMs: 20, previous: (prefill: 0, decode: 0), intervalSeconds: 1)
      == nil)  // a counter is missing
}

@Test func modelGpuPercentAddsBothPhasesAndClampsToHundred() {
  #expect(
    HeatReading.modelGpuPercent(
      prefillMs: 200, decodeMs: 400, previous: (prefill: 0, decode: 0), intervalSeconds: 1) == 60)
  #expect(
    HeatReading.modelGpuPercent(
      prefillMs: 500, decodeMs: 600, previous: (prefill: 100, decode: 200), intervalSeconds: 2) == 40)
  #expect(
    HeatReading.modelGpuPercent(
      prefillMs: 800, decodeMs: 700, previous: (prefill: 0, decode: 0), intervalSeconds: 1)
      == 100)  // clamped, not 150
  #expect(
    HeatReading.modelGpuPercent(
      prefillMs: 1, decodeMs: 1, previous: (prefill: 1, decode: 1), intervalSeconds: 1) == 0)
  // No growth is a real 0, never nil.
}

@Test func decodeSplitPartsAddUpToTheSustainedTotal() {
  let split = HeatReading.decodeSplit(sustainedTps: 100, draftDelta: 30, outputDelta: 90)
  #expect(split.map { abs($0.draft - 100.0 / 3) < 1e-9 } == true)
  #expect(split.map { abs($0.model - 200.0 / 3) < 1e-9 } == true)
  #expect(split.map { abs(($0.draft + $0.model) - 100) < 1e-9 } == true)

  // All draft accepted: the model part is 0, the draft part is everything.
  let allDraft = HeatReading.decodeSplit(sustainedTps: 12, draftDelta: 12, outputDelta: 12)
  #expect(allDraft?.draft == 12)
  #expect(allDraft?.model == 0)

  // No draft accepted: the draft part is 0.
  let none = HeatReading.decodeSplit(sustainedTps: 37.5, draftDelta: 0, outputDelta: 10)
  #expect(none?.draft == 0)
  #expect(none?.model == 37.5)
}

@Test func decodeSplitIsNilForMissingBackwardOrImpossibleCounters() {
  #expect(HeatReading.decodeSplit(sustainedTps: nil, draftDelta: 1, outputDelta: 2) == nil)
  #expect(HeatReading.decodeSplit(sustainedTps: 10, draftDelta: nil, outputDelta: 2) == nil)
  #expect(HeatReading.decodeSplit(sustainedTps: 10, draftDelta: 1, outputDelta: nil) == nil)
  #expect(HeatReading.decodeSplit(sustainedTps: 10, draftDelta: -1, outputDelta: 2) == nil)
  #expect(HeatReading.decodeSplit(sustainedTps: 10, draftDelta: 3, outputDelta: 2) == nil)
  #expect(HeatReading.decodeSplit(sustainedTps: 10, draftDelta: 1, outputDelta: 0) == nil)
}
