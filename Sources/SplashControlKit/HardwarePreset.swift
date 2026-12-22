import Foundation

// MARK: - Hardware Presets

/// The host-derived default sizing. The three numbers move together because that
/// is how they interact — a bigger cache is only affordable if the engine budget
/// leaves host headroom — so the default is a coherent set rather than three
/// independent fields.
///
/// **The recommended preset is derived from this Mac's memory, not from a table
/// of machine names.** A fixed "64 GB Mac" button is a claim about hardware the
/// user may not own, and on a 24 GB machine it offers a budget that does not fit.
///
/// The arithmetic is headroom, not authority: each tier leaves 8–12 GiB for
/// macOS and the rest of the session, which is what keeps the OS from paging the
/// model out mid-request (`docs/performance.md`: splash gives cached memory back
/// under pressure, but *a request in service still takes the memory it needs*
/// within `--max-memory`). Two upstream facts anchor it and are the only ones
/// claimed — `incoai/splash` README § Models states the 4-bit examples need at
/// least 36 GB, 48 GB recommended, and a live server's own auto budget on a
/// 64 GiB host is `memory_plan.device.recommended_max_working_set_bytes`
/// = 51.85 GiB, which is where the 52G below comes from.
public struct HardwarePreset {
  public let maxMemory: String
  public let maxContext: String
  public let maxCacheDisk: String?

  /// The host-derived default. Sizing for a host with
  /// `gib` GiB of unified memory; `nil` takes the smallest documented tier
  /// rather than guessing a large one.
  public static func recommended(physicalGiB gib: Double?) -> HardwarePreset {
    let (memory, context): (String, String)
    let host = gib ?? 24
    switch host {
    case ..<32:
      memory = "\(Int(host - 8))G"
      context = "64K"
    case ..<48:
      memory = "24G"
      context = "64K"
    case ..<60:
      memory = "36G"
      context = "128K"
    case ..<80:
      memory = "52G"
      context = "128K"
    default:
      memory = "80G"
      context = "128K"
    }
    // Disk stays Auto: the server sizes it from free space (≤ 32G); a fixed tier only shrank it.
    return HardwarePreset(maxMemory: memory, maxContext: context, maxCacheDisk: nil)
  }

  /// The write. `check_core.sh` asserts through this: `SplashLog.shared` is
  /// process-global, so a check suite that logged would rotate a running
  /// install's real logs.
  public func set(on config: inout SplashConfig) {
    config.maxMemory = maxMemory
    config.maxContext = maxContext
    config.maxCacheDisk = maxCacheDisk
  }

  public func matches(_ config: SplashConfig) -> Bool {
    config.maxMemory == maxMemory
      && config.maxContext == maxContext
      && (config.maxCacheDisk ?? nil) == maxCacheDisk
  }
}

/// Unified memory in GiB, read from `ProcessInfo`. `nil` when the host cannot
/// be read: callers take the smallest documented tier, never a guess at a
/// large one — the same fallback `HardwarePreset.recommended` applies.
public enum HostMemory {
  public static var physicalGiB: Double? {
    let gib = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824
    return gib > 0 ? gib : nil
  }
}
