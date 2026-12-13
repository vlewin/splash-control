import AppKit
import Testing

@testable import SplashControl

// Rendered-image regression tests for the SnapView cases (issue #90).
// Reference PNGs live in Tests/Snapshots/<case>-<light|dark>.png and are
// OS-specific: they are skipped under CI and whenever the recorded
// Tests/Snapshots/OS_VERSION does not match the running macOS major.minor.
// Record with `SNAPSHOT_RECORD=1 make test`. Actual/diff artifacts go to
// /tmp/snapshots/ (Tests/Snapshots is not gitignored for them).

private var snapshotDir: URL {
  // #filePath = Tests/SplashControlTests/SnapshotTests.swift
  URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .appendingPathComponent("Snapshots")
}

private var osVersionURL: URL {
  snapshotDir.appendingPathComponent("OS_VERSION")
}

private func currentOSVersion() -> String {
  let v = ProcessInfo.processInfo.operatingSystemVersion
  return "\(v.majorVersion).\(v.minorVersion)"
}

/// Any RGBA channel differing by more than this (0-255 scale) counts as a
/// differing pixel; antialiasing noise stays under it.
private let channelTolerance = 8

@MainActor
@Test("SnapView renders match their references", arguments: ["select-widths", "field-states"],
      [false, true])
func snapViewMatchesReference(name: String, dark: Bool) throws {
  if ProcessInfo.processInfo.environment["CI"] != nil { return }

  let refURL = snapshotDir.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png")
  let recording =
    ProcessInfo.processInfo.environment["SNAPSHOT_RECORD"] != nil
    || !FileManager.default.fileExists(atPath: refURL.path)

  if recording {
    try FileManager.default.createDirectory(at: snapshotDir, withIntermediateDirectories: true)
    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)
    guard let png = SnapView.renderPNG(name, dark: dark) else {
      Issue.record("render produced no PNG for \(name)")
      return
    }
    try png.write(to: refURL)
    try currentOSVersion().write(to: osVersionURL, atomically: true, encoding: .utf8)
    return
  }

  // References are tied to one macOS minor; do not compare across versions.
  guard let recorded = try? String(contentsOf: osVersionURL, encoding: .utf8),
    recorded.trimmingCharacters(in: .whitespacesAndNewlines) == currentOSVersion()
  else { return }

  let app = NSApplication.shared
  app.setActivationPolicy(.prohibited)
  guard let actualData = SnapView.renderPNG(name, dark: dark),
    let actualRep = NSBitmapImageRep(data: actualData),
    let refRep = NSBitmapImageRep(data: try Data(contentsOf: refURL))
  else {
    Issue.record("cannot decode \(name) render or reference \(refURL.path)")
    return
  }

  guard actualRep.pixelsWide == refRep.pixelsWide, actualRep.pixelsHigh == refRep.pixelsHigh
  else {
    Issue.record(
      "\(name): size mismatch, actual \(actualRep.pixelsWide)x\(actualRep.pixelsHigh) vs reference \(refRep.pixelsWide)x\(refRep.pixelsHigh)")
    return
  }

  let w = refRep.pixelsWide
  let h = refRep.pixelsHigh
  let bprA = actualRep.bytesPerRow
  let bprR = refRep.bytesPerRow
  guard let pa = actualRep.bitmapData, let pr = refRep.bitmapData else {
    Issue.record("\(name): bitmapData unavailable")
    return
  }
  var diff = 0
  for y in 0..<h {
    for x in 0..<w {
      let ia = y * bprA + x * 4
      let ir = y * bprR + x * 4
      if abs(Int(pa[ia]) - Int(pr[ir])) > channelTolerance
        || abs(Int(pa[ia + 1]) - Int(pr[ir + 1])) > channelTolerance
        || abs(Int(pa[ia + 2]) - Int(pr[ir + 2])) > channelTolerance
        || abs(Int(pa[ia + 3]) - Int(pr[ir + 3])) > channelTolerance {
        diff += 1
      }
    }
  }
  let pct = Double(diff) / Double(w * h) * 100
  guard pct > 0.5 else { return }

  // Write actual + diff next to nothing: /tmp/snapshots is not gitignored.
  let outDir = URL(fileURLWithPath: "/tmp/snapshots", isDirectory: true)
  try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
  let actualURL = outDir.appendingPathComponent("\(name)-\(dark ? "dark" : "light").actual.png")
  let diffURL = outDir.appendingPathComponent("\(name)-\(dark ? "dark" : "light").diff.png")
  try? actualData.write(to: actualURL)
  if let diffRep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h,
    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
    let pd = diffRep.bitmapData
  {
    for y in 0..<h {
      for x in 0..<w {
        let ia = y * bprA + x * 4
        let ir = y * bprR + x * 4
        let o = y * diffRep.bytesPerRow + x * 4
        let differs =
          abs(Int(pa[ia]) - Int(pr[ir])) > channelTolerance
          || abs(Int(pa[ia + 1]) - Int(pr[ir + 1])) > channelTolerance
          || abs(Int(pa[ia + 2]) - Int(pr[ir + 2])) > channelTolerance
          || abs(Int(pa[ia + 3]) - Int(pr[ir + 3])) > channelTolerance
        if differs {
          pd[o] = 255; pd[o + 1] = 0; pd[o + 2] = 0; pd[o + 3] = 255
        } else {
          pd[o] = pa[ia] / 3; pd[o + 1] = pa[ia + 1] / 3; pd[o + 2] = pa[ia + 2] / 3
          pd[o + 3] = pa[ia + 3]
        }
      }
    }
    if let diffPNG = diffRep.representation(using: .png, properties: [:]) {
      try? diffPNG.write(to: diffURL)
    }
  }
  Issue.record(
    """
    \(name)-\(dark ? "dark" : "light"): \(String(format: "%.2f", pct))% of pixels differ (> 0.5%); \
    wrote \(actualURL.path) and \(diffURL.path)
    """)
}
