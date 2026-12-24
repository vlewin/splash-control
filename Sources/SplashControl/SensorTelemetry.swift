import Foundation
import IOKit
import SplashControlKit
import notify

/// Reads the Mac's heat sensors: AppleSMC keys for temperatures, fans and
/// system power, plus the thermal-pressure level via `notify`.
///
/// The SMC keys are undocumented and differ per Mac model, so the key table
/// is enumerated once, by the first read (about 3,600 keys in ~0.15 s), and
/// only the wanted ones (`Tp*`, `Tg*`, `TB*`, `F<i>Ac`, `F<i>Mx`, `FNum`,
/// `PSTR`) are kept with their announced type and size; every poll reads only
/// those. Access is read-only — a key is never written — and an unknown size
/// or type yields nil, never a crash and never a stand-in number. One IOKit
/// connection lives for the life of the app. On any failure all values are nil.
///
/// Not thread-safe on purpose: the only instance lives inside `poller()`,
/// whose serial queue is the one place that opens and reads.
final class SensorTelemetry: @unchecked Sendable {
  @MainActor static func poller() -> HeatPoller {
    let sensors = SensorTelemetry()
    return HeatPoller { sensors.read() }
  }

  // MARK: - AppleSMC struct layout

  /// The AppleSMC user client's parameter struct: 80 bytes, selector 2, in
  /// the canonical SMCParamStruct field order — key 0, version 4,
  /// pLimitData 12, keyInfo 28 (dataSize, dataType, attributes), result 40,
  /// status 41, data8 42, data32 44, payload bytes 48. Verified against a
  /// working probe on real hardware; a wrong layout reads nothing.
  private struct SMCParamData {
    var key: UInt32 = 0
    var version: (UInt8, UInt8, UInt8, UInt8, UInt8, UInt16) = (0, 0, 0, 0, 0, 0)
    var pLimit: (UInt16, UInt16, UInt32, UInt32, UInt32) = (0, 0, 0, 0, 0)
    var keyInfo:
      (
        size: UInt32, type: UInt32, attributes: UInt8, reserved: (UInt8, UInt8, UInt8)
      ) = (0, 0, 0, (0, 0, 0))
    var result: UInt8 = 0
    var status: UInt8 = 0
    var data8: UInt8 = 0
    var data32: UInt32 = 0
    var bytes:
      (
        UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
        UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
        UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
        UInt8, UInt8
      ) = (
        0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
        0, 0
      )
  }

  private struct SensorKey {
    let code: UInt32
    let type: String
    let size: Int

    var name: String {
      SensorTelemetry.name(of: code)
    }
  }

  private var connect: io_connect_t = 0
  private var keys: [SensorKey] = []
  private var thermalCheck: Int32?
  private var prepared = false

  private init() {}

  private func read() -> HeatValues {
    if !prepared {
      prepared = true
      registerThermalPressureCheck()
      buildKeys()
    }
    var values = HeatValues()
    values.level = heatLevel
    values.cpuTemperature = temperatureMean(prefix: "Tp")
    values.gpuTemperature = temperatureMean(prefix: "Tg")
    values.batteryTemperature = temperatureMean(prefix: "TB")
    values.fanRpm = fanRpm
    values.fanPercent = fanPercent
    values.systemWatts = systemWatts
    return values
  }

  // MARK: - IOKit plumbing

  private static func fourCC(_ string: String) -> UInt32 {
    string.utf8.reduce(0) { $0 << 8 | UInt32($1) }
  }

  private static func name(of code: UInt32) -> String {
    String(
      bytes: [24, 16, 8, 0].map { UInt8((code >> UInt32($0)) & 0xFF) }, encoding: .ascii) ?? "?"
  }

  private func call(_ input: inout SMCParamData) -> SMCParamData? {
    guard connect != 0 else { return nil }
    var output = SMCParamData()
    var inputSize = MemoryLayout<SMCParamData>.stride
    var outputSize = MemoryLayout<SMCParamData>.stride
    let result = IOConnectCallStructMethod(connect, 2, &input, inputSize, &output, &outputSize)
    guard result == KERN_SUCCESS, output.result == 0 else { return nil }
    return output
  }

  private func open() {
    let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
    guard service != 0 else { return }
    defer { IOObjectRelease(service) }
    var connect: io_connect_t = 0
    guard IOServiceOpen(service, mach_task_self_, 0, &connect) == KERN_SUCCESS else { return }
    self.connect = connect
  }

  private func readRaw(_ key: SensorKey) -> [UInt8]? {
    // The size comes from the key-info read done once at enumeration; a
    // second info read per key per poll would double the SMC round-trips.
    var read = SMCParamData()
    read.key = key.code
    read.keyInfo.size = UInt32(key.size)
    read.data8 = 5  // read bytes
    guard let out = call(&read) else { return nil }
    return withUnsafeBytes(of: out.bytes) { Array($0.prefix(key.size)) }
  }

  /// One-time enumeration of the whole key table; keeps only the keys this
  /// app reads, with their announced data type and size.
  private func buildKeys() {
    open()
    // #KEY needs the same two-step read as any key: info first, then bytes.
    var info = SMCParamData()
    info.key = Self.fourCC("#KEY")
    info.data8 = 9
    guard let about = call(&info), about.keyInfo.size > 0 else { return }
    var count = SMCParamData()
    count.key = Self.fourCC("#KEY")
    count.keyInfo.size = about.keyInfo.size
    count.data8 = 5
    guard let answered = call(&count),
      let total = HeatReading.decode(
        withUnsafeBytes(of: answered.bytes) { Array($0.prefix(4)) }, type: "ui32")
    else { return }
    var found: [SensorKey] = []
    for index in 0..<Int(total) {
      var request = SMCParamData()
      request.data8 = 8  // key by index
      request.data32 = UInt32(index)
      guard let byIndex = call(&request) else { continue }
      let name = Self.name(of: byIndex.key)
      guard
        name.hasPrefix("Tp") || name.hasPrefix("Tg") || name.hasPrefix("TB")
          || name.hasPrefix("F") || name == "PSTR"
      else { continue }
      var info = SMCParamData()
      info.key = byIndex.key
      info.data8 = 9
      guard let about = call(&info), about.keyInfo.size > 0 else { continue }
      found.append(
        SensorKey(
          code: byIndex.key, type: Self.name(of: about.keyInfo.type),
          size: Int(about.keyInfo.size)))
    }
    keys = found
  }

  private func values(where keep: (String, SensorKey) -> Bool) -> [Double] {
    var values: [Double] = []
    for key in keys {
      let name = key.name
      guard keep(name, key), let raw = readRaw(key),
        let value = HeatReading.decode(raw, type: key.type)
      else { continue }
      values.append(value)
    }
    return values
  }

  // MARK: - Readings

  /// Thermal pressure level 0–4 (0 Nominal … 4 Sleeping), nil when the notify
  /// source is unavailable or reports an unknown level.
  private var heatLevel: Int? {
    var state: UInt64 = 0
    guard let thermalCheck, notify_get_state(thermalCheck, &state) == 0 else { return nil }
    return HeatReading.thermalPressureLevel(Int(state))
  }

  private func temperatureMean(prefix: String) -> Double? {
    let values = values(where: { name, key in
      name.hasPrefix(prefix) && key.type == "flt " && key.size == 4
    })
    return HeatReading.meanTemperature(values)
  }

  /// Actual fan speeds in rpm; empty when there are no fans or no answer.
  /// 0 rpm is a real reading ("Off"), not a missing one.
  private var fanRpm: [Double] {
    values(where: { name, _ in name.hasPrefix("F") && name.hasSuffix("Ac") }).sorted()
  }

  /// Mean of actual over maximum across all fans, 0–100; nil with no fans or
  /// no answer.
  private var fanPercent: Double? {
    let acKeys = keys.filter { $0.name.hasPrefix("F") && $0.name.hasSuffix("Ac") }
    var actuals: [Double] = []
    var maxes: [Double] = []
    for ac in acKeys {
      guard let mxName = HeatReading.fanMaximumKey(forActual: ac.name),
        let mx = keys.first(where: { $0.name == mxName }),
        let actualRaw = readRaw(ac), let actual = HeatReading.decode(actualRaw, type: ac.type),
        let maxRaw = readRaw(mx), let max = HeatReading.decode(maxRaw, type: mx.type)
      else { continue }
      actuals.append(actual)
      maxes.append(max)
    }
    return HeatReading.fanPercent(actuals: actuals, maxes: maxes)
  }

  /// Total system power draw in watts (`PSTR`), nil when unreadable.
  private var systemWatts: Double? {
    guard let key = keys.first(where: { $0.name == "PSTR" }), let raw = readRaw(key) else {
      return nil
    }
    return HeatReading.decode(raw, type: key.type)
  }

  private func registerThermalPressureCheck() {
    var token: Int32 = 0
    guard notify_register_check("com.apple.system.thermalpressurelevel", &token) == 0 else {
      return
    }
    thermalCheck = token
  }
}
