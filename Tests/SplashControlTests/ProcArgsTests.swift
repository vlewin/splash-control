import Darwin
import Foundation
import SplashControlKit
import Testing

@testable import SplashControl

@Test("parseProcArgs: synthetic KERN_PROCARGS2 buffer keeps spaces inside one argv element")
func ProcArgsSyntheticBuffer() throws {
  var buf: [UInt8] = []
  func push(_ s: String) { buf.append(contentsOf: Array(s.utf8) + [0]) }
  buf.append(contentsOf: [3, 0, 0, 0]) // argc = 3, little-endian
  push("/usr/bin/python3") // exec path
  buf.append(contentsOf: [0, 0, 0]) // NUL pad
  push("python3")
  push("--loop-adapter")
  push("/Users/example/Library/Application Support/a.bin")
  let args = try #require(SplashProcess.parseProcArgs(buf))
  #expect(args == ["python3", "--loop-adapter", "/Users/example/Library/Application Support/a.bin"])
  #expect(ServerArguments.memoryFlags(args)["--loop-adapter"]
    == "/Users/example/Library/Application Support/a.bin")
}

@Test("parseProcArgs: truncated buffer yields nil")
func ProcArgsTruncated() {
  #expect(SplashProcess.parseProcArgs([1, 0, 0]) == nil)
}

@Test("parseProcArgs: argc larger than the strings present yields nil")
func ProcArgsShortArgc() {
  var buf: [UInt8] = [2, 0, 0, 0]
  buf.append(contentsOf: Array("/x/python3".utf8) + [0, 0]) // exec path + pad
  buf.append(contentsOf: Array("python3".utf8) + [0]) // only 1 of 2 args
  #expect(SplashProcess.parseProcArgs(buf) == nil)
}

@Test("processArgs: the live process's own argv is readable")
func ProcArgsLiveSmoke() throws {
  let args = try #require(SplashProcess.processArgs(pid: getpid()))
  #expect(!args.isEmpty)
}
