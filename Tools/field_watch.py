"""Opt-in local, read-only observations of YEOYU. No subprocesses or network."""
from collections import Counter
from datetime import datetime, timedelta
import hashlib
import json
import os
from pathlib import Path
import stat
import sys
import tempfile
import time

SUPPORT = Path.home() / "Library/Application Support"
ROOT = SUPPORT / "YEOYU Field"
TOOLS = ("claude", "codex", "agy", "omp")
CATEGORIES = (("시작 예약", "reservation"), ("다른 AI 작업", "reservation"),
              ("스왑", "swap"), ("디스크", "disk"), ("저장 공간", "disk"),
              ("메모리", "memory"), ("CPU", "cpu"), ("예산", "budget"))


def snapshot(now):
    for folder in ("Yeoyu", "OrcaResources"):
        path = SUPPORT / folder / "ledger-v1.json"
        if not path.exists():
            continue
        if path.parent.is_symlink():
            break
        with os.fdopen(os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK), "rb") as f:
            info = os.fstat(f.fileno())
            if (info.st_uid != os.getuid() or not stat.S_ISREG(info.st_mode)
                    or info.st_size >= 8388608 or not 0 <= now - info.st_mtime < 15):
                break
            data = json.load(f)
        state = data["state"]
        if not state.get("samples"):
            break
        return state, key(data["boot"])
    return {}, None


def key(value):
    return hashlib.sha256(str(value).encode()).hexdigest()[:20]


def observe(previous, state, boot, now):
    counts = Counter(samples=1)
    if not state:
        counts["unobserved"] += 1
        return counts, {}
    sample = state["samples"][-1]
    counts["live"] += 1
    counts["protected" if state["enabled"] else "disabled"] += 1
    counts["critical"] += int(sample.get("pressure", 0) >= 4)
    counts["swap_active"] += int(bool(state.get("pressureHistory", {}).get("swapActive")))
    counts["cpu_over_90"] += int(sample.get("cpu", -1) >= 90)
    counts["no_capacity"] += int(state.get("capacity") == 0 and state["enabled"])
    counts["recovering"] += int((state.get("memoryRecovery") or 0) > 0)
    counts["adjusting"] += int(state.get("relief", {}).get("active", 0) > 0)
    # Absolute counters never enter the report. Restart and sampling gaps
    # establish a fresh baseline instead of attributing history to one minute.
    raw = {tool + "_" + event: state.get("guardResults", {}).get(tool, {}).get(event, 0)
           for tool in TOOLS for event in ("allows", "holds")}
    for event in ("allows", "holds"):
        raw["claude_recheck_" + event] = state.get("claudeRechecks", {}).get(event, 0)
    raw["repeated_claude_holds"] = state.get("repeatedClaudeHolds", 0)
    for name in ("lowered", "restored", "ended", "failures"):
        raw[name] = state.get("relief", {}).get(name, 0)
    events = state.get("decisions", [])
    fresh = previous.get("boot") == boot and 0 < now - previous.get("at", 0) <= 150
    cursor = {"at": int(now), "boot": boot, "values": raw,
              "event": key(events[-1]["id"]) if events else None,
              "ready": bool(state.get("capacity", 0) > 0 and state["enabled"]
                            and not state.get("memoryRecovery") and sample.get("pressure", 4) < 4
                            and 0 <= sample.get("cpu", -1) < 80 and sample.get("spare", -1) >= 3)}
    if not fresh:
        counts["baselines"] += 1
        return counts, cursor
    for k, v in raw.items():
        delta = v - previous["values"].get(k, v)
        if delta >= 0:
            counts[k] += delta
    offset = 0
    if previous.get("event"):
        offset = next((i+1 for i, row in enumerate(events)
                       if key(row["id"]) == previous["event"]), 0)
        if not offset:
            counts["history_gaps"] += 1
    last = previous.get("last", {})
    for row in events[offset:]:
        detail = row.get("detail", "")
        if not detail.startswith("사전 보호 · "):
            continue
        stamp = row["timestamp"]
        if " 보류 · " in detail:
            reason = detail.split(" 보류 · ", 1)[1]
            bucket = next((k for term, k in CATEGORIES if term in reason), "other")
            counts["reason_" + bucket] += 1
        if "Claude Code · 셸 작업" not in detail:
            continue
        if detail.endswith(" 통과"):
            last = {"allowed": stamp}
        elif " 보류 · " in detail:
            if 0 <= stamp - last.get("allowed", -1) < 0.4:
                counts["rapid_reversal"] += 1
            if 0 <= stamp - last.get("held", -1) < 0.4:
                counts["rapid_repeat"] += 1
            last = {"held": stamp}
    cursor["last"] = last
    return counts, cursor


def sample():
    now = time.time()
    today = datetime.fromtimestamp(now).date()
    path = ROOT / "totals.json"
    data = json.loads(path.read_bytes()) if path.exists() else {}
    daily = data.get("daily", {})
    state, boot = snapshot(now)
    stats, cursor = observe(data.get("cursor", {}), state, boot, now)
    daily[str(today)] = dict(Counter(daily.get(str(today), {})) + stats)
    daily = {d: item for d, item in daily.items() if str(today-timedelta(days=29)) <= d <= str(today)}
    # Epoch buckets keep repeated local hours separate during DST changes.
    hour = int(now // 3600)
    hourly = data.get("hourly", {})
    hourly[str(hour)] = dict(Counter(hourly.get(str(hour), {})) + stats)
    hourly = {h: item for h, item in hourly.items() if hour - 71 <= int(h) <= hour}
    with tempfile.NamedTemporaryFile(dir=ROOT, delete=False, mode="w") as f:
        json.dump({"daily": daily, "hourly": hourly, "cursor": cursor, "updated": int(now)}, f, sort_keys=True)
    os.replace(f.name, path)


def main(mode):
    os.umask(0o077)
    ROOT.mkdir(mode=0o700, exist_ok=True)
    meta = ROOT.lstat()
    if not stat.S_ISDIR(meta.st_mode) or meta.st_uid != os.getuid() or meta.st_mode & 0o077:
        return 2
    if mode == "sample":
        sample()
        return 0
    data = json.loads((ROOT / "totals.json").read_bytes())
    if mode == "hourly":
        hour = int(time.time() // 3600)
        rows = {datetime.fromtimestamp(int(h) * 3600).astimezone().isoformat(): counts
                for h, counts in data.get("hourly", {}).items() if hour - 71 <= int(h) <= hour}
        print(json.dumps({"updated": datetime.fromtimestamp(data["updated"]).isoformat(),
                          "hourly": rows}, indent=2, sort_keys=True))
        return 0
    if mode == "report":
        print(json.dumps({"updated": datetime.fromtimestamp(data["updated"]).isoformat(),
                          "daily": data["daily"]}, indent=2, sort_keys=True))
        return 0
    if mode == "ready":
        cursor = data["cursor"]
        if not cursor.get("ready") or not 0 <= time.time() - cursor["at"] <= 150:
            return 1
        return 0
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1] if len(sys.argv) == 2 else "report"))
