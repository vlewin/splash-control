import AppKit
import Testing

@testable import SplashControl

/// The toolbar button's AppKit half: the size follows `scale`, the colours follow
/// the appearance, the newest action wins and only the circle takes clicks.
@MainActor @Suite("Ask toolbar button")
struct AskToolbarButtonTests {
  @Test("the button is square at 100 % and at a larger scale")
  func squareAtEveryScale() {
    let button = AskToolbarButton.CircleButton()
    button.applyStyle(isOpen: false, scale: 1)
    #expect(size(button) == 36)

    button.applyStyle(isOpen: false, scale: 1.5)
    #expect(size(button) == 54)
  }

  @Test("only the circle takes clicks, at any origin in its parent")
  func hitTestIsTheCircle() {
    let parent = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 100))
    let button = AskToolbarButton.CircleButton(frame: NSRect(x: 100, y: 20, width: 36, height: 36))
    button.applyStyle(isOpen: false, scale: 1)
    parent.addSubview(button)
    // The centre of the button in the parent's coordinates: (118, 38).
    #expect(button.hitTest(NSPoint(x: 118, y: 38)) != nil)
    #expect(button.hitTest(NSPoint(x: 101, y: 21)) == nil)
    #expect(button.hitTest(NSPoint(x: 135, y: 55)) == nil)
    #expect(button.hitTest(NSPoint(x: 10, y: 10)) == nil)
  }

  @Test("the fill and the hairline follow the view's own appearance")
  func coloursFollowAppearance() {
    for name in [NSAppearance.Name.darkAqua, .aqua] {
      let button = AskToolbarButton.CircleButton()
      button.appearance = NSAppearance(named: name)
      button.applyStyle(isOpen: false, scale: 1)
      var fill: CGColor?
      var hairline: CGColor?
      button.effectiveAppearance.performAsCurrentDrawingAppearance {
        fill = Surfaces.pillBackground.cgColor
        hairline = Surfaces.pillHairline.cgColor
      }
      #expect(button.layer?.backgroundColor == fill, "fill in \(name.rawValue)")
      #expect(button.layer?.borderColor == hairline, "hairline in \(name.rawValue)")
    }
  }

  @Test("the coordinator calls the action it was given last")
  func newestActionWins() {
    var called = ""
    let coordinator = AskToolbarButton.Coordinator { called = "first" }
    coordinator.press()
    #expect(called == "first")
    coordinator.action = { called = "second" }
    coordinator.press()
    #expect(called == "second")
  }
}

/// The width and height the button asks for, ignoring anything AppKit adds.
private func size(_ button: NSView) -> CGFloat? {
  let own = button.constraints.filter {
    ($0.firstItem as? NSView) === button && $0.secondItem == nil
  }
  guard own.count == 2, own.allSatisfy({ $0.constant == own[0].constant }) else { return nil }
  return own[0].constant
}
