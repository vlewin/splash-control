import Testing

@testable import SplashControl

// MARK: - KV pool tile caption

// The pool's ceiling is `memory_plan.budget.kv_capacity_tokens`, not the
// context cap: the cap bounds one request, the budget bounds the pool. Past
// 85 % the pool evicts old prefixes, which is the only warning it carries.

@Test("KV pool: 18% of a 3.6M capacity names the per-request cost, no warning")
func kvPoolCaptionNormal() {
  let caption = kvPoolCaption(
    pool: 653_300, capacity: 3_627_008, ctxCap: 262_144, ctxNative: 262_144)
  #expect(caption.text == "18% of 3.6M · 256K per request")
  #expect(caption.warning == false)
}

@Test("KV pool: 88% warns and swaps the tail for the eviction notice")
func kvPoolCaptionWarning() {
  let caption = kvPoolCaption(
    pool: 880_000, capacity: 1_000_000, ctxCap: 262_144, ctxNative: 262_144)
  #expect(caption.text == "88% of 1.0M · evicting soon")
  #expect(caption.warning == true)
}

@Test("KV pool: no capacity key falls back to the context-cap caption, no warning")
func kvPoolCaptionUnknownCapacity() {
  let capped = kvPoolCaption(pool: 130_000, capacity: nil, ctxCap: 262_144, ctxNative: 262_144)
  #expect(capped.text == "50% of ctx cap · 256K")
  #expect(capped.warning == false)

  // No pool figure at all: the old "-" placeholder, never a warning.
  let unknown = kvPoolCaption(pool: nil, capacity: nil, ctxCap: 262_144, ctxNative: 262_144)
  #expect(unknown.text == "-% of ctx cap · 256K")
  #expect(unknown.warning == false)
}

@Test("KV pool: capacity below 1M reads in K, a capped window is named")
func kvPoolCaptionFormatting() {
  #expect(fmtTokenCount(737_280) == "737K")
  #expect(fmtTokenCount(3_627_008) == "3.6M")
  let capped = kvPoolCaption(pool: nil, capacity: nil, ctxCap: 131_072, ctxNative: 262_144)
  #expect(capped.text == "-% of ctx cap · 128K of 256K window")
}
