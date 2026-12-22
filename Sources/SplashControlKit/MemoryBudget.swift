import Foundation

/// Whether a KV demand fits in RAM, spills to the SSD cache, or overflows it.
public enum Verdict: Equatable {
  case fitsInRAM(spareGiB: Double)
  case spills(toSSDGiB: Double)
  case exceedsSSD(overGiB: Double)
  case unknown  // kvBytesPerToken is nil
}

/// The numbers behind the memory bar: how much the engine can be given once a
/// margin is kept free, and how much of that is left for the KV cache.
public struct MemoryBudget: Equatable {
  public static let gib = 1_073_741_824.0

  public let physicalGiB: Double
  /// macOS recommended working set — the ceiling the plan will actually use.
  public let gpuCeilingGiB: Double
  /// Smallest budget the model can run at at all.
  public let modelFloorGiB: Double
  /// true = floor came from the server, false = estimate.
  public let floorMeasured: Bool
  /// nil = unknown before the first model load.
  public let kvBytesPerToken: Double?

  public init(
    physicalGiB: Double,
    gpuCeilingGiB: Double,
    modelFloorGiB: Double,
    floorMeasured: Bool,
    kvBytesPerToken: Double?
  ) {
    self.physicalGiB = physicalGiB
    self.gpuCeilingGiB = gpuCeilingGiB
    self.modelFloorGiB = modelFloorGiB
    self.floorMeasured = floorMeasured
    self.kvBytesPerToken = kvBytesPerToken
  }

  /// Budget for a given amount kept free: min(physical - free, ceiling), never below 0.
  public func budgetGiB(keepFree: Double) -> Double {
    max(min(physicalGiB - keepFree, gpuCeilingGiB), 0)
  }

  /// Memory left for KV: max(budget - floor, 0).
  public func kvGiB(budget: Double) -> Double {
    max(budget - modelFloorGiB, 0)
  }

  /// Tokens of KV that fit, nil when the page size is unknown.
  public func kvTokens(budget: Double) -> Int? {
    guard let perToken = kvBytesPerToken else { return nil }
    return Int(kvGiB(budget: budget) * Self.gib / perToken)
  }

  /// True when the budget is at least the model's hard floor.
  public func fits(budget: Double) -> Bool {
    budget >= modelFloorGiB
  }

  /// GiB of KV the request needs: lanes x context x bytes per token. nil when the page size is unknown.
  public func demandGiB(lanes: Int, contextTokens: Int) -> Double? {
    guard let perToken = kvBytesPerToken else { return nil }
    return Double(max(lanes, 1)) * Double(contextTokens) * perToken / Self.gib
  }

  /// Does the demand fit in the KV headroom, spill into the SSD cache, or overflow it?
  public func verdict(
    budget: Double,
    lanes: Int,
    contextTokens: Int,
    ssdCacheGiB: Double
  ) -> Verdict {
    guard let demand = demandGiB(lanes: lanes, contextTokens: contextTokens) else {
      return .unknown
    }
    let room = kvGiB(budget: budget)
    if demand <= room { return .fitsInRAM(spareGiB: room - demand) }
    let spill = demand - room
    if spill <= ssdCacheGiB { return .spills(toSSDGiB: spill) }
    return .exceedsSSD(overGiB: spill - ssdCacheGiB)
  }

  /// `--max-cache-disk auto`, per `splash serve --help`: a quarter of the free
  /// space beyond a floor of 10G (5% of a volume under 200G), at most 32G.
  public static func autoSSDCacheGiB(freeGiB: Double, volumeGiB: Double) -> Double {
    let floor = volumeGiB < 200 ? volumeGiB * 0.05 : 10
    return min(32, max(0, (freeGiB - floor) / 4))
  }

  /// Keep-free values to offer in the picker, ascending.
  /// shortcut: one arithmetic sequence; upgrade if the UI ever needs a per-size curve.
  public func snapPoints() -> [Double] {
    let step = physicalGiB <= 24 ? 2.0 : physicalGiB <= 64 ? 4.0 : 8.0
    let start = ceil((physicalGiB - gpuCeilingGiB) / step) * step
    let end = physicalGiB / 2
    var points: [Double] = []
    var value = start
    while value <= end && points.count < 7 {
      points.append(value)
      value += step
    }
    if points.isEmpty { points.append(start) }
    return points
  }

  /// A snap that would cut into a hard stop.
  public func isDimmed(keepFree: Double) -> Bool {
    budgetGiB(keepFree: keepFree) < modelFloorGiB
  }

  /// From the server's /status memory_plan. nil if physical memory, the
  /// recommended working set, or the minimum required is missing.
  public static func measured(_ plan: StatusDTO.MemoryPlan) -> MemoryBudget? {
    guard let physical = plan.device?.physicalMemoryBytes,
      let ceiling = plan.budget?.recommendedWorkingSetBytes,
      let floor = plan.budget?.minimumRequiredBytes
    else { return nil }

    let pageBytes = plan.model?.kvPageBytes
    let pageTokens = plan.model?.kvPageTokens
    let perToken =
      pageBytes != nil && pageTokens != nil && pageTokens! > 0
      ? Double(pageBytes!) / Double(pageTokens!)
      : nil

    return MemoryBudget(
      physicalGiB: Double(physical) / gib,
      gpuCeilingGiB: Double(ceiling) / gib,
      modelFloorGiB: Double(floor) / gib,
      floorMeasured: true,
      kvBytesPerToken: perToken
    )
  }
}
