import Foundation
import Testing

@testable import SplashControl

// Restart Splash Control hands the server to the next instance as owned;
// every other record keeps today's orphan-healing behaviour.

@Test("launch record: a pre-handover record decodes with handedOver nil")
func launchRecordLegacyDecode() throws {
  let json = #"{"pid":42,"appPid":7,"port":9000}"#.data(using: .utf8)!
  let rec = try JSONDecoder().decode(SplashProcess.LaunchedRecord.self, from: json)
  #expect(rec.handedOver == nil)
}

@Test("launch record: handedOver round-trips")
func launchRecordRoundTrip() throws {
  let rec = SplashProcess.LaunchedRecord(pid: 42, appPid: 7, port: 9000, handedOver: true)
  let back = try JSONDecoder().decode(
    SplashProcess.LaunchedRecord.self, from: JSONEncoder().encode(rec))
  #expect(back == rec)
}

@Test("record decision: handed over takes over a live splash, clears otherwise")
func recordDecisionHandover() {
  let rec = SplashProcess.LaunchedRecord(pid: 42, appPid: 7, port: 9000, handedOver: true)
  #expect(SplashProcess.recordDecision(rec, appAlive: false, serverIsSplash: true) == .takeOver)
  #expect(SplashProcess.recordDecision(rec, appAlive: false, serverIsSplash: false) == .clear)
}

@Test("record decision: an ordinary record heals only when the app died")
func recordDecisionOrphan() {
  let rec = SplashProcess.LaunchedRecord(pid: 42, appPid: 7, port: 9000)
  #expect(SplashProcess.recordDecision(rec, appAlive: false, serverIsSplash: true) == .healOrphan)
  #expect(SplashProcess.recordDecision(rec, appAlive: true, serverIsSplash: true) == .none)
  #expect(SplashProcess.recordDecision(nil, appAlive: false, serverIsSplash: false) == .none)
}
