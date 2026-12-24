import Foundation
import Testing

@testable import SplashControl

@Suite("Metrics heat chart rules")
struct MetricsHeatChartTests {
  private static let t0 = Date(timeIntervalSinceReferenceDate: 1_000)

  private func sample(
    _ offset: TimeInterval, level: Int?, gap: Bool = false
  ) -> Sample {
    var s = Sample(date: Self.t0.addingTimeInterval(offset))
    s.heatLevel = level
    s.gap = gap
    return s
  }

  @Test("neighbouring samples with the same level are one band")
  func bandsMerge() {
    let bands = HeatBands.bands(
      from: [
        sample(0, level: 1), sample(1, level: 1), sample(2, level: nil),
        sample(3, level: 2), sample(4, level: 2), sample(5, level: 2),
      ])
    #expect(bands.count == 2)
    #expect(bands[0].level == 1)
    #expect(bands[0].start == Self.t0)
    #expect(bands[0].end == Self.t0.addingTimeInterval(1))
    #expect(bands[1].level == 2)
    #expect(bands[1].start == Self.t0.addingTimeInterval(3))
    #expect(bands[1].end == Self.t0.addingTimeInterval(5))
  }

  @Test("nil and 0 never get a band, and both split one")
  func bandsNilAndZero() {
    let bands = HeatBands.bands(
      from: [
        sample(0, level: 1), sample(1, level: 0), sample(2, level: nil),
        sample(3, level: nil), sample(4, level: 1),
      ])
    #expect(bands.count == 2)
    #expect(bands.allSatisfy { $0.level == 1 })
  }

  @Test("a gap splits a band even when the level continues")
  func bandsGap() {
    // The gap sample carries the same level but is not a reading: the band
    // closes before it and a new one starts after it.
    let bands = HeatBands.bands(
      from: [sample(0, level: 2), sample(1, level: 2, gap: true), sample(2, level: 2)])
    #expect(bands.count == 2)
    #expect(bands[0].end == Self.t0)
    #expect(bands[1].start == Self.t0.addingTimeInterval(2))
    #expect(bands[1].end == Self.t0.addingTimeInterval(2))
  }

  @Test("the decode stack falls back to all-model when there is no split")
  func decodeFallback() {
    #expect(DecodeStack.parts(draft: 37, model: 21, sustained: 58) == (37, 21))
    // sustainedTps without a split counts entirely as "from model".
    #expect(DecodeStack.parts(draft: nil, model: nil, sustained: 58) == (0, 58))
    // No sustained rate: no parts, the bucket stays empty.
    #expect(DecodeStack.parts(draft: nil, model: nil, sustained: nil) == (nil, nil))
  }

  @Test("the GPU limit hides only while every visible value is 100")
  func gpuLimitVisibility() {
    let window: TimeInterval = 900
    func at(_ offset: TimeInterval, limit: Int?) -> Sample {
      var s = sample(offset, level: nil)
      s.gpuLimitPercent = limit
      return s
    }
    #expect(!showsGpuLimit(samples: [at(0, limit: 100), at(1, limit: 100)], window: window))
    #expect(showsGpuLimit(samples: [at(0, limit: 100), at(1, limit: 60)], window: window))
    // A reading older than the window does not count.
    #expect(
      !showsGpuLimit(
        samples: [at(-window - 60, limit: 60), at(0, limit: nil), at(1, limit: 100)],
        window: window))
  }
}
