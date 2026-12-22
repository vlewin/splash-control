import Foundation

/// Last measured memory plan per floor-flag combination (UserDefaults JSON).
/// Lets the budget bar show measured numbers while the server is stopped or
/// runs another combination; "est." is left for combinations never run.
public struct MeasuredBudgets {
  public struct Entry: Codable, Equatable {
    var floorGiB: Double
    var gpuCeilingGiB: Double
    var kvBytesPerToken: Double?
  }

  public static let defaultsKey = "measured_budgets_v1"

  /// Stable key: floor flags sorted, "k=v" joined by "\n".
  public static func key(_ flags: [String: String]) -> String {
    flags.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "\n")
  }

  public static func load(_ d: UserDefaults = .standard) -> [String: Entry] {
    guard let data = d.data(forKey: defaultsKey),
      let saved = try? JSONDecoder().decode([String: Entry].self, from: data)
    else { return [:] }
    return saved
  }

  public static func record(
    _ b: MemoryBudget, flags: [String: String], _ d: UserDefaults = .standard
  ) {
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

  public static func lookup(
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

  /// For a combination never run: the GPU ceiling is the host's (any entry), and
  /// KV bytes per token follow the model and KV format, not the floor flags.
  public static func borrowed(
    flags: [String: String], _ d: UserDefaults = .standard
  ) -> (gpuCeilingGiB: Double, kvBytesPerToken: Double?)? {
    let all = load(d)
    guard let any = all.values.first else { return nil }
    let same = all.first { k, _ in
      let f = Dictionary(
        uniqueKeysWithValues: k.split(separator: "\n").map { line -> (String, String) in
          let kv = line.split(separator: "=", maxSplits: 1)
          return (String(kv[0]), kv.count > 1 ? String(kv[1]) : "")
        })
      return f["--model"] == flags["--model"] && f["--kv-format"] == flags["--kv-format"]
    }?.value
    return (any.gpuCeilingGiB, same?.kvBytesPerToken)
  }
}
