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
