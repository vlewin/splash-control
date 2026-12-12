import SwiftUI

/// 45° stripes, 4 pt ink / 4 pt gap (DESIGN.md § 2.14). The GPU cap and the SSD
/// spill strip use it; a flat fill is never a substitute.
struct HatchPattern: View {
  private let color: Color

  init(color: Color) {
    self.color = color
  }

  var body: some View {
    Canvas { context, size in
      var offset = -size.height
      while offset < size.width + size.height {
        var stripe = Path()
        stripe.move(to: CGPoint(x: offset, y: 0))
        stripe.addLine(to: CGPoint(x: offset + size.height, y: size.height))
        context.stroke(stripe, with: .color(color), lineWidth: 4)
        offset += 8
      }
    }
  }
}
