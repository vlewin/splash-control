import Foundation
import SplashControlKit
import Testing

@testable import SplashControl

private let flash = "ISTA-DASLab/Qwen3.8-Flash-Next-GSQ-RCO-GGUF:Q2_0"
private let qwen4 = "unsloth/Qwen4-35B-A3B-GGUF:UD-Q4_K_M"

// MARK: - Family gating

@Test("family: flash-next and qwen4 ids resolve, anything else is nil")
func ModelPresetFamily() {
  #expect(ModelPreset.family(for: flash) == "Qwen3.8 Flash-Next")
  #expect(ModelPreset.family(for: qwen4) == "Qwen4-35B-A3B")
  #expect(ModelPreset.family(for: "mlx-community/Qwen3.8-27B-4bit") == nil)
}

@Test("ModelPreset: Flash-Next has no Max Quality preset")
func ModelPresetFlashHasNoMaxQuality() {
  var config = SplashConfig()
  config.model = flash
  #expect(ModelPreset.presets(for: config)[.maxQuality] == nil)
  #expect(
    ModelPreset.unavailableReason(.maxQuality, config: config) ==
      "No loop adapter for Qwen3.8 Flash-Next")
  #expect(ModelPreset.unavailableReason(.maxSpeed, config: config) == "")
  #expect(ModelPreset.presets(for: config)[.maxSpeed]?.minMaxMemoryGiB == 48)
}

@Test("ModelPreset: Qwen4 Max Quality needs a loop adapter folder")
func ModelPresetQwen4MaxQualityGated() {
  var config = SplashConfig()
  config.model = qwen4
  #expect(ModelPreset.presets(for: config)[.maxQuality] == nil)
  #expect(
    ModelPreset.unavailableReason(.maxQuality, config: config) ==
      "Set a loop adapter folder below first")

  config.loopAdapter = "   "
  #expect(ModelPreset.presets(for: config)[.maxQuality] == nil)

  config.loopAdapter = "/models/loop"
  let quality = ModelPreset.presets(for: config)[.maxQuality]
  #expect(quality?.loopAdapterEnabled == true)
  #expect(quality?.minMaxMemoryGiB == 36)
}

@Test("ModelPreset: an unknown family has no presets")
func ModelPresetUnknownFamily() {
  var config = SplashConfig()
  config.model = "some/other-model"
  #expect(ModelPreset.presets(for: config).isEmpty)
  #expect(
    ModelPreset.unavailableReason(.lowMemory, config: config) ==
      "No preset table for this model family")
}

// MARK: - Apply and compare

@Test("ModelPreset.set writes expert memory and loop flag only")
func ModelPresetSetKeepsAdapterPath() {
  var config = SplashConfig()
  config.model = qwen4
  config.loopAdapter = "/models/loop"
  config.expertMemory = "8G"
  config.loopAdapterEnabled = false

  ModelPreset.presets(for: config)[.maxQuality]!.set(on: &config)
  #expect(config.expertMemory == nil)
  #expect(config.loopAdapterEnabled == true)
  #expect(config.loopAdapter == "/models/loop")
  #expect(ModelPreset.presets(for: config)[.maxQuality]!.matches(config))
}

@Test("ModelPreset.matches treats nil and \"auto\" expert memory as equal")
func ModelPresetMatchesAutoAsEqual() {
  var config = SplashConfig()
  config.model = flash
  config.expertMemory = "auto"
  config.loopAdapterEnabled = false
  let maxSpeed = ModelPreset.presets(for: config)[.maxSpeed]!
  #expect(maxSpeed.matches(config))

  config.expertMemory = "16G"
  #expect(!maxSpeed.matches(config))
}

@Test func modelQuantTag() {
  #expect(ModelPreset.quant(for: "ukisai/Swift-Qwen4-35B-A3B-GGUF:Q4_K_XL") == "Q4_K_XL")
  #expect(ModelPreset.quant(for: "org/repo") == nil)
  #expect(ModelPreset.quant(for: "org/repo:") == nil)
}
