import AppKit
import SwiftUI

/// Offscreen render of one named view for agents/tests (issue #90).
/// `SplashControl --snap <case> --out <png> [--dark]`. Never starts the
/// tray or the server; exits when the PNG is written.
///
/// Renders via `displayIgnoringOpacity(_:in:)` into an offscreen bitmap:
/// `cacheDisplay` composites nothing for an offscreen window, and
/// `ImageRenderer` draws AppKit-backed controls as placeholders.
@MainActor
enum SnapView {
  static var cases: [String: () -> AnyView] = [
    "select-widths": { AnyView(selectWidths) },
    "field-states": { AnyView(fieldStates) },
  ]

  /// Saved-runs snap case (see `CodingBenchHistoryCard.savedRunsSnap`),
  /// registered at launch from main.swift: this file compiles standalone in
  /// check_core.sh, which has no coding-bench sources.
  static func register(_ name: String, _ builder: @escaping () -> AnyView) {
    cases[name] = builder
  }

  static func run(_ args: [String]) -> Never {
    func value(_ flag: String) -> String? {
      guard let i = args.firstIndex(of: flag), args.indices.contains(i + 1) else { return nil }
      return args[i + 1]
    }
    guard let name = value("--snap"), cases[name] != nil else {
      FileHandle.standardError.write(
        Data("unknown case; valid: \(cases.keys.sorted().joined(separator: ", "))\n".utf8))
      exit(2)
    }
    guard let out = value("--out") else {
      FileHandle.standardError.write(Data("missing --out <png>\n".utf8))
      exit(2)
    }
    NSApplication.shared.setActivationPolicy(.prohibited)
    // Failsafe: a hung render must not wedge the agent.
    DispatchQueue.main.asyncAfter(deadline: .now() + 8) { exit(3) }

    // The saved-runs card is a 7-column table: 480 pt would squeeze every
    // column, so it renders at a realistic window width. header-chips and the
    // two metrics cases render at the tab's 760 pt minimum width.
    let width: CGFloat =
      name == "ask-field" || name == "ask-panel" || name == "ask-panel-long"
      ? 1056
      : name == "saved-runs"
        ? 880
        : name == "header-chips" || name == "metrics-header" || name == "metrics-heat"
          || name == "metrics-unmarked"
          || name == "metrics-marker"
          || name == "mcp-settings"
          ? 760
          : 480
    guard let png = renderPNG(name, dark: args.contains("--dark"), width: width),
      (try? png.write(to: URL(fileURLWithPath: out))) != nil
    else {
      FileHandle.standardError.write(Data("snap render failed\n".utf8))
      exit(1)
    }
    exit(0)
  }

  /// Renders one case to PNG data; no exit. Used by `run` and SnapshotTests.
  /// `width` is the render frame: the saved-runs card needs the real column
  /// budget, the narrow default suits the form cases.
  static func renderPNG(_ name: String, dark: Bool, width: CGFloat = 480) -> Data? {
    guard let selfCase = cases[name] else { return nil }
    let host = NSHostingView(
      rootView: selfCase().padding(16).frame(width: width).fixedSize(
        horizontal: false, vertical: true))
    host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    host.layoutSubtreeIfNeeded()
    host.frame.size = host.fittingSize
    let win = SnapWindow(
      contentRect: NSRect(x: -10000, y: -10000, width: host.frame.width, height: host.frame.height),
      styleMask: [.borderless], backing: .buffered, defer: false)
    win.contentView = host
    win.orderFront(nil)
    win.makeFirstResponder(nil)
    RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    host.display()
    host.layoutSubtreeIfNeeded()

    guard let rep = render(host), let png = rep.representation(using: .png, properties: [:]) else {
      return nil
    }
    // Never closed: tearing AppKit windows down mid-process races the test
    // harness's exit (objc_release crash). `run` exits right after anyway.
    windows.append(win)
    return png
  }

  /// Windows kept alive for the life of the process; see renderPNG.
  private static var windows: [NSWindow] = []

  /// Offscreen window that never takes key/main: a key window draws a focus
  /// ring on the first TextField, which is display state, not case content.
  private final class SnapWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
  }

  /// Rasterise the hosting view into a bitmap by driving AppKit's own
  /// display path into an offscreen context.
  private static func render(_ host: NSView) -> NSBitmapImageRep? {
    let scale = host.window?.backingScaleFactor ?? 2
    guard
      let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: Int(host.bounds.width * scale),
        pixelsHigh: Int(host.bounds.height * scale), bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
      )
    else { return nil }
    rep.size = host.bounds.size
    guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ctx
    host.displayIgnoringOpacity(host.bounds, in: ctx)
    NSGraphicsContext.restoreGraphicsState()
    return rep
  }

  // MARK: - Cases

  static var selectWidths: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Text("lanes")
        Spacer()
        SelectField(selection: .constant("a"), options: [("4 lanes", "a")])
      }
      HStack {
        Text("quant")
        Spacer()
        SelectField(selection: .constant("a"), options: [("INT8 (Compact, Default)", "a")])
      }
      HStack {
        Text("kv")
        Spacer()
        SelectField(selection: .constant("a"), options: [("FP32 (Default)", "a")])
      }
      HStack {
        Text("ctx")
        Spacer()
        TextField("48G", text: .constant("48G"))
          .zoomField()
          .controlWidth(.s, scale: 1)
      }
    }
  }

  static var fieldStates: some View {
    VStack(alignment: .leading, spacing: 12) {
      TextField("idle", text: .constant("48G"))
        .zoomField()
      TextField("idle", text: .constant("a"))
        .zoomField()
    }
  }
}
