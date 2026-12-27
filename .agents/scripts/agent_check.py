#!/usr/bin/env python3
"""Check a brief before an agent starts, and read real times from Pi's logs.

  agent_check.py check BRIEF.md --thinking low [--reason "..."] [--role review]
  agent_check.py times "text from the brief" [--limit 15]
  agent_check.py times --worktree FOLDER-PART [--limit 15]    safer: a brief can be quoted elsewhere
  agent_check.py running [--max 2]      Pi agents busy now, all projects together. Heat level 2 is
                                        only shown; from level 3 no NEW start
  agent_check.py stuck [--minutes 45]   agents in a loop, silent, or over the time limit; exit 1 if any

check: exit 1 when the brief breaks a rule; its size only warns. times: read-only, never prints message text.
"""
import argparse
import json
import re
import subprocess
import sys
import time
from datetime import datetime
from pathlib import Path

PI_DIR = Path.home() / ".pi/agent/sessions"
SOURCE = re.compile(r"\b[\w+-]+\.(?:swift|py|ts|tsx|js|sh|rs|go|metal|m|mm|h|c|cpp)\b")


def is_test(name):
    return re.search(r"(^test_|tests?\.|_test\.|[-.]test\.|\.spec\.)", name, re.I) is not None


def size_warning(text, max_files=5):
    files = sorted({f for f in SOURCE.findall(text) if not is_test(f)})
    if len(files) > max_files:
        return f"{len(files)} app files named, more than {max_files}: split it if you can ({', '.join(files)})"
    return ""


def check(text, thinking, reason="", role="code"):
    problems = []
    if role == "code" and "start editing after reading the files" not in text.lower():
        problems.append('missing: "The decisions are made. Start editing after reading the files."')
    if "done when" not in text.lower():
        problems.append('missing: "Done when ..."')
    if thinking not in ("off", "minimal", "low") and not reason.strip():
        problems.append(f"thinking '{thinking}' needs --reason; copying a pattern needs only low")
    return problems


def stamp(event):
    return datetime.fromisoformat(event["timestamp"].replace("Z", "+00:00")).timestamp()


def text_of(message):
    content = message.get("content", "")
    if isinstance(content, str):
        return content
    return " ".join(c.get("text", "") for c in content if c.get("type") == "text")


def measure(path, needle, now):
    events = []
    for line in path.read_text(errors="replace").splitlines():
        try:
            event = json.loads(line)
        except ValueError:
            continue  # last line of a session still being written
        if event.get("message") and event.get("timestamp"):
            events.append(event)
    starts = [i for i, e in enumerate(events) if e["message"].get("role") == "user"
              and needle.lower() in text_of(e["message"]).lower()]
    if not starts:
        return None
    events = events[starts[0]:]
    start, first_edit, model, tools, out, thought = stamp(events[0]), None, 0, 0, 0, 0
    for e in events:
        m = e["message"]
        if m.get("role") == "toolResult":
            tools += m.get("durationMs") or 0
        if m.get("role") != "assistant":
            continue
        model += m.get("durationMs") or 0
        usage = m.get("usage") or {}
        out += usage.get("output", 0)
        thought += usage.get("reasoning", 0)
        names = {c.get("name") for c in m.get("content", []) if c.get("type") == "toolCall"}
        if first_edit is None and names & {"edit", "write"}:
            first_edit = stamp(e)
    last = events[-1]["message"]
    asking = any(c.get("type") == "toolCall" and re.search(r"agent_check\.py\W+running", json.dumps(c))
                 for c in last.get("content", []) if isinstance(c, dict))
    done = last.get("role") == "assistant" and last.get("stopReason") in ("stop", "aborted")
    end = stamp(events[-1]) if done else now
    return dict(asking=asking, start=start, first_edit=first_edit, end=end, done=done, last=stamp(events[-1]),
                minutes=(end - start) / 60, model=model / 6e4, tools=tools / 6e4,
                thinking=100 * thought / out if out else 0)


ORCHESTRATOR = 20  # messages to the thread; a coding or review agent gets a few


ORCHESTRATES = re.compile(r'"name": ?"[^"]*delegate_task"|"arguments": ?\{[^}]*role-orchestrator/SKILL\.md')


def not_a_worker(log):
    """An orchestrator (also with a fresh context), or a chat assistant whose folder is in no git repository."""
    if len(re.findall(r'"role": ?"user"', log)) >= ORCHESTRATOR or ORCHESTRATES.search(log):
        return True
    try:
        cwd = json.loads(log.split("\n", 1)[0]).get("cwd")
    except ValueError:
        return False
    folder = Path(cwd) if cwd else None
    return bool(folder and folder.is_dir() and not any((f / ".git").exists() for f in (folder, *folder.parents)))


def pi_folders():
    """Folders in which a Pi process is alive, or None when that cannot be read."""
    pids = [r.split()[0] for r in tool("ps", "-axo", "pid=,comm=").splitlines() if r.split()[1:] == ["pi"]]
    out = tool("lsof", "-a", "-d", "cwd", "-p", ",".join(pids), "-Fn") if pids else ""
    return {line[1:] for line in out.splitlines() if line.startswith("n")} or None

def in_command(log, folders):
    """A command is still running: the log ends with a tool call and Pi is alive in that folder."""
    last = next((e["message"] for e in map(parsed, reversed(log.splitlines())) if e.get("message")), {})
    if not any(isinstance(c, dict) and c.get("type") == "toolCall" for c in last.get("content") or []):
        return False
    return folders is None or parsed(log.split("\n", 1)[0]).get("cwd") in folders

def running(pi_dir, now, quiet_min=10, command_min=60):
    """Runs without a final answer that wrote to their log in the last minutes; a long command writes nothing,
    so a run inside one counts for longer.
    Left out: the Pi agent that is calling this right now, and everything in not_a_worker()."""
    folders = pi_folders()
    latest = {}  # one folder, one agent: a run stopped from outside leaves no last line, so the latest run decides
    for path in sorted(pi_dir.glob("*/*.jsonl")):
        quiet = (now - path.stat().st_mtime) / 60
        if quiet > command_min:
            continue
        log = path.read_text(errors="replace")
        if not_a_worker(log) or (quiet > quiet_min and not in_command(log, folders)):
            continue
        r = measure(path, "", now)
        if r and r["last"] >= latest.get(path.parent, r)["last"]:
            latest[path.parent] = r
    return [(f.name.strip("-")[-40:], r) for f, r in latest.items() if not r["done"] and not r["asking"]]


def looping(events, window=40, times=3):
    """The call that gave the same result again and again, or "". Long waits (sleep 10 or more) do not count."""
    calls, seen = {}, []
    for e in events:
        m = e["message"]
        if m.get("role") == "assistant" and isinstance(m.get("content"), list):
            calls.update({c.get("id"): json.dumps([c.get("name"), c.get("arguments")], sort_keys=True)
                          for c in m["content"] if c.get("type") == "toolCall"})
        elif m.get("role") == "toolResult" and m.get("toolCallId") in calls:
            seen.append((calls[m["toolCallId"]], text_of(m)))
    seen = [x for x in seen[-window:] if not re.search(r"sleep \d{2,}", x[0])]
    # Only a loop that still goes on: the newest call itself must be a repeated one.
    return seen[-1][0] if seen and seen.count(seen[-1]) >= times else ""


def stuck(pi_dir, now, limit=45, silent=15, forget=60):
    """Lines about agents that need a look. Orchestrators count too, but without the time limit."""
    found = []
    for path in sorted(pi_dir.glob("*/*.jsonl")):
        if path.stat().st_mtime < now - forget * 60:
            continue
        log = path.read_text(errors="replace")
        r = measure(path, "", now)
        if not r or r["done"]:
            continue
        events = [e for e in map(parsed, log.splitlines()) if e.get("message") and e.get("timestamp")]
        quiet, why = (now - r["last"]) / 60, []
        call = looping(events)
        if call:
            why.append("LOOP, same call and same result: " + call[:120])
        if quiet >= silent:
            why.append(f"SILENT for {silent}+ min (or stopped from outside)")
        if r["minutes"] > limit and not not_a_worker(log):
            why.append(f"OVER {limit} min")
        found += [f"{path.parent.name.strip('-')[-40:]} {path.stem[-6:]}: {w}" for w in why]
    return found


def parsed(line):
    try:
        event = json.loads(line)
    except ValueError:
        return {}  # last line of a session still being written
    return event if isinstance(event, dict) else {}


HEAT = ["nominal", "moderate", "heavy", "trapping", "sleeping"]  # macOS OSThermalNotification.h


def tool(*command):
    try:
        return subprocess.run(command, capture_output=True, text=True, timeout=10).stdout
    except (OSError, subprocess.SubprocessError):
        return ""


def heat_level():
    """0 to 4, or None when macOS gives no usable answer."""
    m = re.fullmatch(r"com\.apple\.system\.thermalpressurelevel ([0-4])",
                     tool("notifyutil", "-g", "com.apple.system.thermalpressurelevel").strip())
    return int(m[1]) if m else None


def steady_heat(read=heat_level, wait=time.sleep):
    """The lower of two readings 30 s apart, so a short peak does not count."""
    first = read()
    if first is None or first < 3:
        return first
    wait(30)
    second = read()
    return None if second is None else min(first, second)


def top_cpu(count=3):
    rows = [line.split(None, 1) for line in tool("ps", "-Aceo", "pcpu=,comm=", "-r").splitlines()[:count]]
    return ", ".join(f"{r[1].strip()} {r[0]}%" for r in rows if len(r) == 2) or "unknown"


def heat_limit(limit, level):
    return limit if level is None or level < 3 else 0


def clock(seconds):
    return datetime.fromtimestamp(seconds).strftime("%Y-%m-%d %H:%M:%S")


def report(name, r, limit):
    state = f"ended {clock(r['end'])}" if r["done"] else f"NOT ENDED, last log entry {clock(r['last'])}"
    lines = [name, f"  started {clock(r['start'])}, {state}, {r['minutes']:.1f} min"]
    edit = f"after {(r['first_edit'] - r['start']) / 60:.1f} min" if r["first_edit"] else "none"
    lines.append(f"  first edit {edit}; model {r['model']:.1f} min, commands {r['tools']:.1f} min, "
                 f"thinking {r['thinking']:.0f}% of the output")
    if limit:
        left = limit - r["minutes"]
        lines.append(f"  limit {limit:g} min: " + (f"{left:.1f} min left" if left >= 0 else f"OVER by {-left:.1f} min"))
    return "\n".join(lines)


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest="cmd", required=True)
    c = sub.add_parser("check")
    c.add_argument("brief", type=Path)
    c.add_argument("--thinking", required=True, choices=["off", "minimal", "low", "medium", "high"])
    c.add_argument("--reason", default="")
    c.add_argument("--role", default="code", choices=["code", "review", "research"])
    c.add_argument("--max-files", type=int, default=5)
    t = sub.add_parser("times")
    t.add_argument("needle", nargs="?", default="")
    t.add_argument("--worktree", default="", help="part of the session folder name")
    t.add_argument("--limit", type=float)
    t.add_argument("--days", type=float, default=3)
    t.add_argument("--pi-dir", type=Path, default=PI_DIR)
    n = sub.add_parser("running")
    n.add_argument("--max", type=int, default=2)
    n.add_argument("--pi-dir", type=Path, default=PI_DIR)
    k = sub.add_parser("stuck")
    k.add_argument("--minutes", type=float, default=45)
    k.add_argument("--pi-dir", type=Path, default=PI_DIR)
    a = p.parse_args(argv)
    if a.cmd == "stuck":
        found = stuck(a.pi_dir, time.time(), int(a.minutes))
        print("\n".join(found) or "ok: no agent is stuck")
        return 1 if found else 0
    if a.cmd == "check":
        text = a.brief.read_text()
        problems = check(text, a.thinking, a.reason, a.role)
        if a.role == "code" and size_warning(text, a.max_files):
            print("WARNING: " + size_warning(text, a.max_files))
        print("\n".join("NO: " + x for x in problems) or "ok: brief can go out")
        return 1 if problems else 0
    if a.cmd == "running":
        busy = running(a.pi_dir, time.time())
        for name, r in busy:
            print(f"  {name}, last sign of life {clock(r['last'])}")
        limit = a.max
        if len(busy) < a.max:  # full anyway: the heat changes nothing
            level = steady_heat()
            limit = heat_limit(a.max, level)
            if level is None:
                print("NOTE: heat level unknown, normal limit used")
            elif level >= 2:
                print(f"HEAT: level {level} ({HEAT[level]}), limit {limit}. "
                      f"Busiest programs: {top_cpu()}")
        go = len(busy) < limit
        print(f"{len(busy)} of {limit} busy: " + ("start the next one" if go else "WAIT"))
        if not go and limit < a.max:
            print("Leave running agents alone. Try again in a few minutes; tell the user after about 15 minutes.")
        return 0 if go else 1
    if not a.needle and not a.worktree:
        p.error("times needs a text or --worktree")
    now, found = time.time(), 0
    for path in sorted(a.pi_dir.glob("*/*.jsonl")):
        if a.worktree not in path.parent.name or path.stat().st_mtime < now - a.days * 86400:
            continue
        r = measure(path, a.needle, now)
        if r:
            found += 1
            print(report(path.parent.name.strip("-")[-40:], r, a.limit))
    if not found:
        print("no Pi session found (other programs are not read)")
    return 0 if found else 1


if __name__ == "__main__":
    sys.exit(main())
