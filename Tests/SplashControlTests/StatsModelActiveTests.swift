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
