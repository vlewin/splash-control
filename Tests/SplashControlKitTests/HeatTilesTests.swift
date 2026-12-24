import Foundation
import SplashControlKit
import Testing

@Suite("Heat tiles")
struct HeatTilesTests {
  @Test("every heat level has its word, an unknown one is missing")
  func heatLevels() {
    #expect(HeatTiles.heat(level: 0) == HeatTiles.Tile(value: "Normal", suffix: "level 0 of 4", detail: ""))
    #expect(HeatTiles.heat(level: 1) == HeatTiles.Tile(value: "Moderate", suffix: "level 1 of 4", detail: ""))
    #expect(HeatTiles.heat(level: 2) == HeatTiles.Tile(value: "Heavy", suffix: "level 2 of 4", detail: ""))
    #expect(HeatTiles.heat(level: 3) == HeatTiles.Tile(value: "Trapping", suffix: "level 3 of 4", detail: ""))
    #expect(HeatTiles.heat(level: 4) == HeatTiles.Tile(value: "Sleeping", suffix: "level 4 of 4", detail: ""))
    #expect(HeatTiles.heat(level: nil) == HeatTiles.missing)
    #expect(HeatTiles.heat(level: 5) == HeatTiles.missing)
    #expect(HeatTiles.heat(level: -1) == HeatTiles.missing)
  }

  @Test("chip temperature takes the higher reading and lists both")
  func chipTemperature() {
    #expect(
      HeatTiles.chip(cpu: 63, gpu: 65)
        == HeatTiles.Tile(value: "65 °C", detail: "CPU 63 · GPU 65"))
    // One present: that one alone, as value and detail.
    #expect(
      HeatTiles.chip(cpu: 41, gpu: nil) == HeatTiles.Tile(value: "41 °C", detail: "CPU 41"))
    #expect(
      HeatTiles.chip(cpu: nil, gpu: 39) == HeatTiles.Tile(value: "39 °C", detail: "GPU 39"))
    #expect(HeatTiles.chip(cpu: nil, gpu: nil) == HeatTiles.missing)
  }

  @Test("fans list every rpm over maximum; all at 0 is Off, none is missing")
  func fans() {
    #expect(
      HeatTiles.fans(rpm: [4480, 4600], percent: 58)
        == HeatTiles.Tile(value: "4,480 · 4,600", suffix: "rpm", detail: "58% of maximum"))
    #expect(
      HeatTiles.fans(rpm: [1200], percent: 30)
        == HeatTiles.Tile(value: "1,200", suffix: "rpm", detail: "30% of maximum"))
    #expect(
      HeatTiles.fans(rpm: [0, 0], percent: 0) == HeatTiles.Tile(value: "Off", detail: "0 rpm"))
    #expect(HeatTiles.fans(rpm: [], percent: nil) == HeatTiles.missing)
    // rpm present but no percent answer: the speeds still show.
    #expect(
      HeatTiles.fans(rpm: [4480], percent: nil)
        == HeatTiles.Tile(value: "4,480", suffix: "rpm", detail: "–"))
  }

  @Test("power shows watts with the battery temperature below")
  func power() {
    #expect(
      HeatTiles.power(watts: 34, batteryC: 35)
        == HeatTiles.Tile(value: "34 W", detail: "Battery 35 °C"))
    #expect(HeatTiles.power(watts: 9, batteryC: nil) == HeatTiles.Tile(value: "9 W", detail: "–"))
    #expect(HeatTiles.power(watts: nil, batteryC: 31) == HeatTiles.missing)
  }

  @Test("all nil reads missing everywhere, never 0")
  func allNil() {
    let allMissing = [
      HeatTiles.heat(level: nil), HeatTiles.chip(cpu: nil, gpu: nil),
      HeatTiles.fans(rpm: [], percent: nil), HeatTiles.power(watts: nil, batteryC: nil),
    ]
    for tile in allMissing {
      #expect(tile == HeatTiles.missing)
      #expect(tile.value == "–")
      #expect(tile.detail == "Not available")
    }
  }
}
