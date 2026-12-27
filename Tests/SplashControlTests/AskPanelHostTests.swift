import SplashControlKit
import Testing

@testable import SplashControl

// The panel only ever shows three states; `serverState` is pure, so each one
// is checked on its own without a server. `ready` is the optional field the
// server omits while the engine loads, so "no ready value" is loading, not
// stopped — the process decides stopped.

@Test("a process that is not up reads as stopped")
func stoppedAndFailedReadAsStopped() {
  #expect(AskPanelHost.serverState(state: .stopped, ready: nil) == .stopped)
  #expect(AskPanelHost.serverState(state: .stopped, ready: true) == .stopped)
  #expect(AskPanelHost.serverState(state: .failed("boom"), ready: nil) == .stopped)
  #expect(AskPanelHost.serverState(state: .failed("boom"), ready: true) == .stopped)
}

@Test("a process in the middle of starting or restarting reads as loading")
func startingAndRestartingReadAsLoading() {
  #expect(AskPanelHost.serverState(state: .starting, ready: nil) == .loading)
  #expect(AskPanelHost.serverState(state: .starting, ready: false) == .loading)
  #expect(AskPanelHost.serverState(state: .restarting, ready: true) == .loading)
}

@Test("only a running process with a ready engine reads as running")
func runningWithReadyReadsAsRunning() {
  #expect(AskPanelHost.serverState(state: .running, ready: true) == .running)
}

@Test("a running process whose status says nothing reads as loading")
func runningWithoutReadyReadsAsLoading() {
  #expect(AskPanelHost.serverState(state: .running, ready: false) == .loading)
  #expect(AskPanelHost.serverState(state: .running, ready: nil) == .loading)
}

@Test("the toolbar button's accessibility identifier is the one Tests/UI looks up")
func toolbarButtonIdentifierIsFixed() {
  #expect(AskToolbarButton.accessibilityIdentifier == "main.ask")
}
