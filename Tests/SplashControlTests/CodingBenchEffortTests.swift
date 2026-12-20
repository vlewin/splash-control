import Foundation
import Testing

@testable import SplashControl

// CodingBenchEffort contract: Harbor 0.28.0 per-agent --effort menus, the
// default (first option), and argv emission. Pure policy: no process, no I/O.

@Test func codingBenchEffortOptionsPerAgent() {
  #expect(
    CodingBenchEffort.options(for: "terminus-2")
      == ["none", "minimal", "low", "medium", "high", "xhigh", "max", "default"])
  #expect(
    CodingBenchEffort.options(for: "claude-code") == ["low", "medium", "high", "xhigh", "max"])
  #expect(
    CodingBenchEffort.options(for: "codex")
      == ["none", "minimal", "low", "medium", "high", "xhigh", "max"])
  #expect(
    CodingBenchEffort.options(for: "mini-swe-agent")
      == ["none", "minimal", "low", "medium", "high", "xhigh", "max"])
  #expect(
    CodingBenchEffort.options(for: "pi")
      == ["off", "minimal", "low", "medium", "high", "xhigh", "max"])
  // Unknown/custom agents take no --effort.
  #expect(CodingBenchEffort.options(for: "opencode-v2") == nil)
  #expect(CodingBenchEffort.options(for: "custom-agent") == nil)
}

@Test func codingBenchEffortDefaultOptionIsFirstElement() {
  #expect(CodingBenchEffort.defaultOption(for: "terminus-2") == "none")
  #expect(CodingBenchEffort.defaultOption(for: "claude-code") == "low")
  #expect(CodingBenchEffort.defaultOption(for: "codex") == "none")
  #expect(CodingBenchEffort.defaultOption(for: "mini-swe-agent") == "none")
  #expect(CodingBenchEffort.defaultOption(for: "pi") == "off")
  #expect(CodingBenchEffort.defaultOption(for: "opencode-v2") == nil)
}

@Test func codingBenchEffortResolveKeepsValidAndCoercesInvalid() {
  // Valid stored value wins.
  #expect(CodingBenchEffort.resolve("high", for: "terminus-2") == "high")
  #expect(CodingBenchEffort.resolve("low", for: "terminus-2") == "low")
  // Invalid stored value coerces to the agent's default.
  #expect(CodingBenchEffort.resolve("none", for: "claude-code") == "low")
  #expect(CodingBenchEffort.resolve("none", for: "pi") == "off")
  #expect(CodingBenchEffort.resolve("bogus", for: "codex") == "none")
  // Omitted agents always resolve to nil.
  #expect(CodingBenchEffort.resolve("medium", for: "opencode-v2") == nil)
  #expect(CodingBenchEffort.resolve("medium", for: "custom-agent") == nil)
}

@Test func codingBenchEffortArgumentsEmitsOrOmits() {
  #expect(CodingBenchEffort.arguments("high", for: "pi") == ["--effort", "high"])
  #expect(CodingBenchEffort.arguments("none", for: "claude-code") == ["--effort", "low"])
  #expect(CodingBenchEffort.arguments("low", for: "opencode-v2") == [])
  #expect(CodingBenchEffort.arguments("low", for: "custom-agent") == [])
}
