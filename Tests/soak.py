"""Passive macOS dashboard observation. Only numeric, aggregate samples leave memory."""
import argparse
import json
import statistics
import subprocess
import time
from pathlib import Path

def observe(cli, seconds, period=10):
    start = time.monotonic()
    samples = []
    last = None
    missed = 0
    first_requests = None
    last_requests = None
    for step in range(1 + seconds // period):
        time.sleep(max(0, start + step * period - time.monotonic()))
        try:
            state = json.loads(subprocess.check_output([cli, "effect"], timeout=6))
        except subprocess.TimeoutExpired:
            missed += 1
            continue
        if not state.get("workers"):
            missed += 1
            continue
        workers = state["workers"]
        if not state["monitor"] or not workers["enabled"]:
            raise RuntimeError("dashboard not active or CPU protection off")
        if last and workers["sample"] <= last["sample"]:
            missed += 1
            continue
        if last and any(workers[k] < last[k] for k in ("lowered", "restored", "ended", "failures")):
            raise RuntimeError("dashboard counters reset")
        # Policy samples count pressure, not actions taken for an agent.
        requests = dict(allowed=state["guardAllows"], held=state["guardHolds"],
                        shellDelays=state["shells"]["delayed"])
        if last_requests and any(requests[k] < last_requests[k] for k in requests):
            raise RuntimeError("request counters reset")
        if first_requests is None:
            first_requests = requests
        last_requests = requests
        last = workers
        samples.append((workers, state["policy"], state["shells"]["sessions"]))
    if len(samples) < 2:
        raise RuntimeError("insufficient measurements")
    first = samples[0][0]
    return dict(seconds=round(time.monotonic() - start), samples=len(samples), missed=missed,
                medianAgents=statistics.median(w["agents"] for w, _, _ in samples),
                maxLinked=max(n for _, _, n in samples), holdSamples=sum(p == "hold" for _, p, _ in samples),
                requests={k: last_requests[k] - first_requests[k] for k in first_requests},
                initialActive=first["active"], finalActive=last["active"],
                **{k: last[k] - first[k] for k in ("lowered", "restored", "ended", "failures")})

if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--seconds", type=int, default=3600)
    parser.add_argument("--cli", type=Path, default=Path(__file__).resolve().parents[1] / "dist/Yeoyu/yeoyu")
    args = parser.parse_args()
    if args.seconds < 10 or args.seconds % 10:
        parser.error("use a multiple of 10 seconds")
    report = observe(args.cli, args.seconds)
    print(json.dumps(report))
    if report["missed"] or report["failures"]:
        raise SystemExit(1)
