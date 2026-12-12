import Foundation
import Testing

@testable import SplashControl

@Test("memoryFlags: keeps only the memory flags, drops --port")
func MemoryFlagsServeStyle() {
  #expect(
    SplashProcess.memoryFlags(
      ["serve", "--model", "a/b:Q2", "--max-memory", "48G", "--port", "9000"]
    ) == ["--model": "a/b:Q2", "--max-memory": "48G"]
  )
}

@Test("memoryFlags: --flag=value and bare boolean flags")
func MemoryFlagsEqualsAndBoolean() {
  #expect(
    SplashProcess.memoryFlags(["--max-context=256K", "--language-only"])
      == ["--max-context": "256K", "--language-only": ""]
  )
}

@Test("memoryFlags: adopted python argv equals our serve argv")
func MemoryFlagsAdoptedEqualsServe() {
  #expect(
    SplashProcess.memoryFlags([
      "/x/python3", "-u", "-m", "server.server", "/models/a",
      "--model", "a/b", "--binary", "/x/splash", "--max-memory", "48G",
      "--allowed-host=localhost",
    ]) == SplashProcess.memoryFlags([
      "serve", "--model", "a/b", "--max-memory", "48G", "--allowed-host", "localhost",
    ])
  )
}

@Test("memoryFlags: a differing --expert-memory makes the dictionaries unequal")
func MemoryFlagsExpertMemoryDiffers() {
  #expect(
    SplashProcess.memoryFlags(["--expert-memory", "on"])
      != SplashProcess.memoryFlags(["--expert-memory", "off"])
  )
}
