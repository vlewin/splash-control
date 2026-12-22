import Testing

@testable import SplashControl

// CodingBenchHistoryCard.compactModelName: the saved-runs Model column's
// compact label. Pure string policy: no I/O, no SwiftUI.

@Test func compactModelNameDropsOwnerAndPackagingSuffix() {
  #expect(
    CodingBenchHistoryCard.compactModelName("unsloth/Qwen4-35B-A3B-GGUF:UD-Q4_K_M")
      == "Qwen4 35B A3B")
  #expect(
    CodingBenchHistoryCard.compactModelName("mlx-community/Qwen3.8-27B-4bit")
      == "Qwen3.8 27B 4bit")
  #expect(
    CodingBenchHistoryCard.compactModelName("prism-ml/Ternary-Bonsai-2-27B-gguf:PQ2_0")
      == "Ternary Bonsai 2 27B")
}

@Test func compactModelNameKeepsBareIds() {
  #expect(CodingBenchHistoryCard.compactModelName("Qwen4-35B-A3B") == "Qwen4 35B A3B")
  #expect(CodingBenchHistoryCard.compactModelName("") == "")
  // Degenerate input passes through unchanged (split yields no components).
  #expect(CodingBenchHistoryCard.compactModelName("/") == "/")
}
