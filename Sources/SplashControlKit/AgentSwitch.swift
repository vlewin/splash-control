/// Whether `load_model` may start, decided before anything changes.
///
/// The order of the cases is the order of the answers: a caller that asked for a
/// model that is not installed hears that first, not that the machine is busy.
public enum AgentSwitchDecision: Equatable, Sendable {
  /// Start the switch.
  case allowed
  /// The model is already serving: nothing to do, and no restart.
  case alreadyLoaded
  case notInstalled
  case noRoom
  /// Another switch is running; a second one is refused, not queued.
  case switching
  /// Live traffic is decoding; the restart would destroy it.
  case busy
}

public enum AgentSwitch {
  /// - Parameters:
  ///   - installed: the model ids on this Mac. Nothing is downloaded or deleted.
  ///   - serves: the model the server is serving now, nil while it is down.
  ///   - fits: the memory check's answer, nil when the check could not run.
  ///   - activeRequests: requests decoding or queued right now.
  ///   - switching: whether a switch started by an agent is already running.
  public static func decide(
    requested: String,
    installed: [String],
    serves: String?,
    fits: Bool?,
    activeRequests: Int,
    switching: Bool
  ) -> AgentSwitchDecision {
    guard installed.contains(requested) else { return .notInstalled }
    if serves == requested { return .alreadyLoaded }
    if fits == false { return .noRoom }
    if switching { return .switching }
    if activeRequests > 0 { return .busy }
    return .allowed
  }
}
