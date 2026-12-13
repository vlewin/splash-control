import Foundation

/// Last measured memory plan per floor-flag combination (UserDefaults JSON).
/// Lets the budget bar show measured numbers while the server is stopped or
/// runs another combination; "est." is left for combinations never run.
struct MeasuredBudgets {
  struct Entry: Codable, Equatable {
    var floorGiB: Double
    var gpuCeilingGiB: Double
    var kvBytesPerToken: Double?
  }

  static let defaultsKey = "measured_budgets_v1"

  /// Stable key: floor flags sorted, "k=v" joined by "\n".
  static func key(_ flags: [String: String]) -> String {
    flags.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "\n")
  }

  static func load(_ d: UserDefaults = .standard) -> [String: Entry] {
    guard let data = d.data(forKey: defaultsKey),
      let saved = try? JSONDecoder().decode([String: Entry].self, from: data)
    else { return [:] }
    return saved
  }

  static func record(_ b: MemoryBudget, flags: [String: String], _ d: UserDefaults = .standard) {
    guard b.floorMeasured else { return }
    var all = load(d)
    let entry = Entry(
      floorGiB: b.modelFloorGiB, gpuCeilingGiB: b.gpuCeilingGiB,
      kvBytesPerToken: b.kvBytesPerToken)
    let k = key(flags)
    if all[k] == entry { return }
    all[k] = entry
    if let data = try? JSONEncoder().encode(all) { d.set(data, forKey: defaultsKey) }
  }

  static func lookup(
    flags: [String: String], physicalGiB: Double, _ d: UserDefaults = .standard
  ) -> MemoryBudget? {
    guard let entry = load(d)[key(flags)] else { return nil }
    return MemoryBudget(
      physicalGiB: physicalGiB,
      gpuCeilingGiB: entry.gpuCeilingGiB,
      modelFloorGiB: entry.floorGiB,
      floorMeasured: true,
      kvBytesPerToken: entry.kvBytesPerToken
    )
  }
}
