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
  static let cases: [String: () -> AnyView] = [
    "select-widths": { AnyView(selectWidths) },
    "field-states": { AnyView(fieldStates) },
  ]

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
    let selfCase = cases[name]!

    NSApplication.shared.setActivationPolicy(.prohibited)
    // Failsafe: a hung render must not wedge the agent.
    DispatchQueue.main.asyncAfter(deadline: .now() + 8) { exit(3) }

    let view = selfCase()
    let host = NSHostingView(
      rootView: view.padding(16).frame(width: 480).fixedSize(horizontal: false, vertical: true))
    host.appearance = NSAppearance(named: args.contains("--dark") ? .darkAqua : .aqua)
    host.layoutSubtreeIfNeeded()
    host.frame.size = host.fittingSize
    let win = NSWindow(
      contentRect: NSRect(x: -10000, y: -10000, width: host.frame.width, height: host.frame.height),
      styleMask: [.borderless], backing: .buffered, defer: false)
    win.contentView = host
    win.orderFront(nil)
    RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    host.display()
    host.layoutSubtreeIfNeeded()

    guard let rep = render(host),
      let png = rep.representation(using: .png, properties: [:]),
      (try? png.write(to: URL(fileURLWithPath: out))) != nil
    else {
      FileHandle.standardError.write(Data("snap render failed\n".utf8))
      exit(1)
    }
    exit(0)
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
