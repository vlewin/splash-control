import Foundation
import Testing

@testable import SplashControl

@Suite("Model stats reservoir")
struct ModelStatsReservoirTests {
  @Test("a full list replaces its oldest values")
  func replacesOldest() {
    var r = ModelStats.Reservoir()
    for _ in 0..<r.limit { r.add(10) }
    for _ in 0..<r.limit { r.add(200) }
    #expect(r.values.count == r.limit)
    #expect(r.percentile(0.5) == 200)
  }

  @Test("the values stay in the order they were measured")
  func keepsOrder() {
    var r = ModelStats.Reservoir()
    for v in 0..<(r.limit + 2) { r.add(Double(v)) }
    #expect(r.values.first == 2)
    #expect(r.values.last == Double(r.limit + 1))
  }

  @MainActor
  @Test("loading duplicate rows keeps the newer samples, whatever their order in the file")
  func loadMergesOldestFirst() throws {
    let key = ModelStats.Key(
      model: "m", kvFormat: "", maxContext: "", maxMemory: "", maxCacheDisk: "")
    var old = ModelStats.Row(key: key)
    old.lastSeen = 100
    var new = ModelStats.Row(key: key)
    new.lastSeen = 200
    for _ in 0..<1024 {
      old.decodeReservoir.add(10)
      new.decodeReservoir.add(200)
    }
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("stats-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: url) }
    for rows in [[old, new], [new, old]] {
      try JSONEncoder().encode(rows).write(to: url)
      let stats = ModelStats(fileURL: url)
      #expect(stats.rows.count == 1)
      #expect(stats.rows.first?.decodeReservoir.percentile(0.5) == 200)
    }
  }
}
