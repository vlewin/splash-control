import Darwin
import Foundation
import Testing

@testable import SplashControl

@Test("parseEstablishments keeps only client-side connections to the port")
func parseEstablishmentsFiltersServerSideAndOwnPid() {
  let lsof = """
  python3.1 100 alice 7u IPv4 0x1 0t0 TCP 127.0.0.1:50768->127.0.0.1:9000 (ESTABLISHED)
  python3.1 100 alice 9u IPv4 0x2 0t0 TCP 127.0.0.1:50783->127.0.0.1:9000 (ESTABLISHED)
  python3.1 101 alice 8u IPv4 0x3 0t0 TCP *:9000 (LISTEN)
  python3.1 101 alice 12u IPv4 0x4 0t0 TCP 127.0.0.1:9000->127.0.0.1:50768 (ESTABLISHED)
  python3.1 999 alice 7u IPv4 0x5 0t0 TCP 127.0.0.1:50800->127.0.0.1:9000 (ESTABLISHED)
  python3.1 102 alice 7u IPv4 0x6 0t0 TCP 192.168.1.2:51000->192.168.1.3:8000 (ESTABLISHED)
  """
  let found = CallerMonitor.parseEstablishments(lsof, port: 9000, excluding: 999)
  #expect(found.count == 1)
  #expect(found[100]?.count == 2)
  #expect(found[100]?.peer == "127.0.0.1:50768")
}

@Test("label shows the executable and script, never the full argv")
func callerLabelIsShort() {
  #expect(
    CallerMonitor.label(
      "/Users/alice/projects/app/.venv/bin/python scratch/judge_bias.py --workers 4"
    ) == "python · judge_bias.py")
  #expect(CallerMonitor.label("/opt/homebrew/bin/python3 -m my_agent.cli --port 9000") == "python3 · my_agent.cli")
  #expect(CallerMonitor.label("/opt/homebrew/bin/splash serve --api-key secret") == "splash")
  #expect(CallerMonitor.label("") == "unknown")
}

@Test("ancestorChain walks through shells and skips launchd/login")
func ancestorChainResolvesParentThroughShell() {
  let table: [pid_t: (ppid: pid_t, command: String)] = [
    200: (ppid: 100, command: "/bin/zsh -c python scratch/judge_bias.py"),
    100: (ppid: 1, command: "/opt/homebrew/bin/opencode serve"),
    70: (ppid: 60, command: "/bin/zsh -l"),
    60: (ppid: 50, command: "login -pf alice"),
    50: (ppid: 1, command: "/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal"),
    1: (ppid: 0, command: "/sbin/launchd"),
  ]
  #expect(CallerMonitor.ancestorChain(from: 200) { table[$0] } == ["opencode", "zsh"])
  #expect(CallerMonitor.ancestorChain(from: 100) { table[$0] } == ["opencode"])
  #expect(CallerMonitor.ancestorChain(from: 70) { table[$0] } == ["Terminal", "zsh"])
  #expect(CallerMonitor.ancestorChain(from: 1) { table[$0] } == [])
  #expect(CallerMonitor.ancestorChain(from: 0) { table[$0] } == [])
}

@Test("canSignal refuses stale, own, and splash pids")
func canSignalGuardsAgainstPidReuse() {
  let lsof = """
  opencode 100 alice 14u IPv4 0x1 0t0 TCP 127.0.0.1:58900->127.0.0.1:9000 (ESTABLISHED)
  """
  let found = CallerMonitor.parseEstablishments(lsof, port: 9000, excluding: 999)
  let caller = CallerInfo(pid: 100, process: "opencode", peer: "127.0.0.1:58900", connections: 1)
  let command = "/opt/homebrew/bin/opencode serve --stdio --port 0"

  #expect(CallerMonitor.canSignal(caller, command: command, found: found, ownPid: 999))
  #expect(!CallerMonitor.canSignal(caller, command: command, found: found, ownPid: 100))
  #expect(
    !CallerMonitor.canSignal(
      caller, command: command,
      found: CallerMonitor.parseEstablishments("", port: 9000, excluding: 999), ownPid: 999))
  let splash = "/opt/homebrew/bin/python3 -m server.server --port 9000"
  #expect(!CallerMonitor.canSignal(caller, command: splash, found: found, ownPid: 999))
}

@Test("parseProcess reads ppid, start, elapsed, and the full command")
func parseProcessReadsPsColumns() {
  let ps = """
     1 Fri Nov 27 12:38:07 2026     02-09:58:57 /opt/homebrew/bin/opencode serve --service
  """
  let details = CallerMonitor.parseProcess(ps)
  #expect(details.ppid == 1)
  #expect(details.started == "Fri Nov 27 12:38:07 2026")
  #expect(details.elapsed == "02-09:58:57")
  #expect(details.command == "/opt/homebrew/bin/opencode serve --service")
  #expect(CallerMonitor.label(details.command) == "opencode")
}

@Test("compactElapsed shortens ps elapsed tokens")
func compactElapsedShortensTokens() {
  #expect(CallerMonitor.compactElapsed("02-09:58:57") == "2d 9h")
  #expect(CallerMonitor.compactElapsed("09:58:57") == "9h 58m")
  #expect(CallerMonitor.compactElapsed("00:05:12") == "5m")
  #expect(CallerMonitor.compactElapsed("00:00:09") == "9s")
}
