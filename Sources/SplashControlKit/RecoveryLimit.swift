import Foundation

/// How often the app may start an ended server again on its own.
///
/// A server that ends without the app asking for it comes back — at most
/// `maxAttempts` times inside `window`. A start the user asked for (Live's
/// Start, the tray, a restart) clears the count with `reset()`.
public struct RecoveryLimit: Equatable {
  /// Attempts inside the window before recovery refuses.
  public static let maxAttempts = 3
  /// The window the attempts are counted in.
  public static let window: TimeInterval = 600

  /// When each allowed attempt happened, oldest first.
  private var attempts: [Date] = []

  public init() {}

  /// True and remembered when fewer than `maxAttempts` attempts lie within
  /// the last `window` seconds; false otherwise (the caller then reports the
  /// limit instead of starting the server).
  public mutating func allow(now: Date) -> Bool {
    attempts.removeAll { now.timeIntervalSince($0) >= Self.window }
    guard attempts.count < Self.maxAttempts else { return false }
    attempts.append(now)
    return true
  }

  /// How many attempts are currently counted — the attempt number is
  /// `attemptCount + 1` once `allow` returned true.
  public var attemptCount: Int { attempts.count }

  /// Attempts inside the window as of `now`, without storing anything — the
  /// count the decision is made on, pruned like `allow` prunes.
  public func attemptsInWindow(now: Date) -> Int {
    attempts.filter { now.timeIntervalSince($0) < Self.window }.count
  }

  /// A start or restart the user asked for begins a fresh count.
  public mutating func reset() { attempts = [] }
}
