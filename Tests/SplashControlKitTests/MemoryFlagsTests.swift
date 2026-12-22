import Foundation
import SplashControlKit
import Testing

@Test("memoryFlags: keeps only the memory flags, drops --port and calculator inputs")
func MemoryFlagsServeStyle() {
  #expect(
    ServerArguments.memoryFlags(
      ["serve", "--model", "a/b:Q2", "--max-memory", "48G", "--max-context", "256K", "--port", "9000"]
    ) == ["--model": "a/b:Q2"]
  )
}

@Test("memoryFlags: --flag=value and bare boolean flags")
func MemoryFlagsEqualsAndBoolean() {
  #expect(
    ServerArguments.memoryFlags(["--kv-format=q8", "--language-only"])
      == ["--kv-format": "q8", "--language-only": ""]
  )
}

@Test("memoryFlags: calculator inputs alone yield an empty set")
func MemoryFlagsCalculatorInputsIgnored() {
  #expect(
    ServerArguments.memoryFlags(["--max-context", "256K", "--max-cache-disk", "8G"]) == [:]
  )
}

@Test("memoryFlags: adopted python argv equals our serve argv")
func MemoryFlagsAdoptedEqualsServe() {
  #expect(
    ServerArguments.memoryFlags([
      "/x/python3", "-u", "-m", "server.server", "/models/a",
      "--model", "a/b", "--binary", "/x/splash", "--max-memory", "48G",
      "--allowed-host=localhost",
    ]) == ServerArguments.memoryFlags([
      "serve", "--model", "a/b", "--max-memory", "48G", "--allowed-host", "localhost",
    ])
  )
}

@Test("memoryFlags: a differing --expert-memory makes the dictionaries unequal")
func MemoryFlagsExpertMemoryDiffers() {
  #expect(
    ServerArguments.memoryFlags(["--expert-memory", "on"])
      != ServerArguments.memoryFlags(["--expert-memory", "off"])
  )
}
