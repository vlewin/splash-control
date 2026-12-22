import Foundation
import SplashControlKit
import Testing

private func disk(_ json: String) throws -> StatusDTO.Disk {
  let status = try JSONDecoder().decode(StatusDTO.self, from: Data(json.utf8))
  return try #require(status.disk)
}

@Test("a full SSD cache without failures is not a warning")
func fullDiskWithoutFailuresIsNotWarning() throws {
  #expect(try disk(#"{"disk":{"capacity_bytes":100,"used_bytes":100}}"#).isWarning == false)
}

@Test("13 refused of 969 demotions is not a warning")
func refusedBelowTenPercentIsNotWarning() throws {
  #expect(try disk(#"{"disk":{"kv_demotions":956,"kv_demotions_refused":13}}"#).isWarning == false)
}

@Test("exactly ten percent refused is a warning")
func refusedAtTenPercentIsWarning() throws {
  #expect(try disk(#"{"disk":{"kv_demotions":90,"kv_demotions_refused":10}}"#).isWarning)
}

@Test("each disk failure counter warns independently")
func eachDiskFailureWarns() throws {
  for key in ["kv_demotion_failures", "kv_copy_failures", "kv_restore_failures"] {
    #expect(try disk("{\"disk\":{\"\(key)\":1}}").isWarning)
  }
  for key in ["checksum_failures", "cut_copies"] {
    #expect(try disk("{\"disk\":{\"damage\":{\"\(key)\":1}}}").isWarning)
  }
}

@Test("missing warning keys decode as no warning")
func missingDiskWarningKeysAreNotWarning() throws {
  #expect(try disk(#"{"disk":{}}"#).isWarning == false)
}

@Test("new disk failure keys decode")
func newDiskFailureKeysDecode() throws {
  let value = try disk(#"{"disk":{"kv_demotion_failures":2,"kv_copy_failures":3}}"#)
  #expect(value.kvDemotionFailures == 2)
  #expect(value.kvCopyFailures == 3)
}
