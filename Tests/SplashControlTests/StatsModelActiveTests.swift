import Foundation
import SplashControlKit
import Testing

@testable import SplashControl

private func status(_ json: String) -> StatusDTO {
  try! JSONDecoder().decode(StatusDTO.self, from: Data(json.utf8))
}

@Test("in-flight work comes from live scheduler gauges")
func inFlightGauges() {
  #expect(!StatsModel.inFlight(status("{}")))
  #expect(!StatsModel.inFlight(status(#"{"scheduler":{"decoding":0,"prefilling":0,"queued":0}}"#)))
  #expect(StatsModel.inFlight(status(#"{"scheduler":{"decoding":1}}"#)))
  #expect(StatsModel.inFlight(status(#"{"scheduler":{"prefilling":1}}"#)))
  #expect(StatsModel.inFlight(status(#"{"scheduler":{"queued":1}}"#)))
}

@Test("heat: a poll without sensor values shows them as missing, not the last ones")
@MainActor func missingHeatIsNotTheLastValue() {
  let stats = StatsModel()
  var heat = HeatValues()
  heat.level = 2
  heat.gpuTemperature = 88
  heat.fanRpm = [7400]
  stats.ingest(status("{}"), powerMode: nil, heat: heat)
  #expect(stats.samples.last?.heatLevel == 2)
  #expect(stats.samples.last?.gpuTemperature == 88)
  #expect(stats.samples.last?.fanRpm == [7400])
  stats.ingest(status("{}"), powerMode: nil)
  #expect(stats.samples.last?.heatLevel == nil)
  #expect(stats.samples.last?.gpuTemperature == nil)
  #expect(stats.samples.last?.fanRpm == [])
}

@Test("decode caption: nothing yet, drafts accepted, held while idle, no drafts")
@MainActor func decodeCaptionStates() {
  func poll(_ tokens: Int, _ ms: Int, _ drafted: Int, _ accepted: Int) -> StatusDTO {
    status(
      """
      {"metrics":{"decode_output_tokens":\(tokens),"decode_wall_ms":\(ms),
      "drafted_tokens":\(drafted),"accepted_draft_tokens":\(accepted)}}
      """)
  }
  let stats = StatsModel()
  stats.ingest(poll(100, 1000, 100, 20), powerMode: nil)
  #expect(stats.displayTps == nil)
  #expect(stats.decodeCaption == "no decode measured yet")
  stats.ingest(poll(300, 2000, 300, 90), powerMode: nil)
  #expect(stats.displayTps == 200)
  #expect(stats.decodeCaption == "35% of drafts accepted")
  stats.ingest(poll(300, 2000, 300, 90), powerMode: nil)
  #expect(stats.decodeCaption == "35% of drafts accepted")
  stats.ingest(poll(360, 3000, 300, 90), powerMode: nil)
  #expect(stats.displayTps == 60)
  #expect(stats.decodeCaption == "sustained")
}
