import Foundation

/// One reading of the Mac's heat sensors. Every value is missing until a read
/// gave one; 0 is never a stand-in.
public struct HeatValues: Sendable, Equatable {
  /// Thermal pressure level 0–4 (0 Nominal … 4 Sleeping).
  public var level: Int?
  public var cpuTemperature: Double?
  public var gpuTemperature: Double?
  public var batteryTemperature: Double?
  /// Actual fan speeds in rpm; empty when there are no fans or no answer.
  /// 0 rpm is a real reading ("Off"), not a missing one.
  public var fanRpm: [Double] = []
  public var fanPercent: Double?
  /// Total system power draw in watts.
  public var systemWatts: Double?

  public init() {}
}

/// Reads the heat sensors off the main thread, one read at a time.
///
/// `read` runs only on this poller's own serial queue, so whatever it opens
/// and uses is never touched from two threads. A poll starts a read with its
/// own time and later asks for the values of that time: a read that is still
/// running, or that belongs to an earlier poll, gives nil instead of old values.
@MainActor
public final class HeatPoller {
  private let read: @Sendable () -> HeatValues
  // Not `.utility`: under full load, exactly when heat matters, the values
  // would come too late for their poll.
  private let queue = DispatchQueue(label: "heat-sensors", qos: .userInitiated)
  private var reading = false
  private var latest: (poll: Date, values: HeatValues)?

  public init(read: @escaping @Sendable () -> HeatValues) {
    self.read = read
  }

  /// Starts the read for the poll that began at `poll`. Does nothing while an
  /// earlier read is still running: that poll goes without values.
  public func start(poll: Date) {
    guard !reading else { return }
    reading = true
    let read = read
    queue.async {
      let values = read()
      Task { @MainActor in
        self.latest = (poll, values)
        self.reading = false
      }
    }
  }

  /// The values read for exactly this poll, nil when there are none (yet).
  public func values(poll: Date) -> HeatValues? {
    guard let latest, latest.poll == poll else { return nil }
    return latest.values
  }
}
