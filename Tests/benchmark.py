"""Local scheduling cost, not a memory or throughput stress test. No user project or model."""
import json
import math
import os
from pathlib import Path
import statistics
import subprocess
import sys
import tempfile
import time

# Each child writes two timestamps to its own file in the private fixture.
if len(sys.argv) == 2 and sys.argv[1] in ("0", "1", "2", "3"):
    start = time.clock_gettime_ns(time.CLOCK_MONOTONIC)
    time.sleep(0.15)
    Path(sys.argv[1]).write_text(f"{start} {time.clock_gettime_ns(time.CLOCK_MONOTONIC)}")
    sys.exit(0)

root = Path(__file__).resolve().parents[1]
exe = root / "dist/Yeoyu/yeoyu"
base = root / ".integration"
base.mkdir(exist_ok=True)
with tempfile.TemporaryDirectory(dir=base) as tmp:
    home = Path(tmp)
    ctx = dict(cwd=home, env=dict(HOME=tmp, PATH="/usr/bin:/bin"),
               stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    children = [[sys.executable, str(Path(__file__).resolve()), str(i)] for i in range(4)]
    cli = [str(exe), "--state-dir", str(home/"state")]
    def trial(managed):
        for i in range(4):
            (home/str(i)).unlink(missing_ok=True)
        begin = time.clock_gettime_ns(time.CLOCK_MONOTONIC)
        if managed:
            args = [*cli, "batch", "--timeout", "8", "--max", "2", "--"]
            for i, cmd in enumerate(children):
                if i:
                    args.append(":::")
                args.extend(cmd)
            subprocess.run(args, check=True, **ctx)
        else:
            running = [subprocess.Popen(c, **ctx) for c in children]
            for job in running:
                if job.wait() != 0:
                    raise RuntimeError("fixture failed")
        elapsed = round((time.clock_gettime_ns(time.CLOCK_MONOTONIC)-begin)/1e6, 1)
        events = []
        for i in range(4):
            start, end = map(int,(home/str(i)).read_text().split())
            events.extend([(start,1),(end,-1)])
        active = peak = 0
        for _, delta in sorted(events):
            active += delta
            peak = max(peak, active)
        assert active == 0 and (not managed or peak <= 2), (managed,active,peak,events)
        return (elapsed, peak)

    durations = {False: [], True: []}
    results = {False: [], True: []}
    for rep in range(4):
        for mode in (False, True) if rep % 2 == 0 else (True, False):
            results[mode].append(trial(mode))
    for rep in range(24):
        for mode in (False, True) if rep % 2 == 0 else (True, False):
            prefix = [*cli, "run", "light", "--"] if mode else []
            start = time.clock_gettime_ns(time.CLOCK_MONOTONIC)
            subprocess.run([*prefix, "/usr/bin/true"], check=True, **ctx)
            durations[mode].append((time.clock_gettime_ns(time.CLOCK_MONOTONIC)-start)/1e6)
    for mode in (False, True):
        print(json.dumps(dict(mode="batch-max-2" if mode else "direct",
              peakOverlap=max(peak for _,peak in results[mode]),
              medianTotalMs=round(statistics.median(t for t,_ in results[mode]),1),
              lightP95Ms=round(sorted(durations[mode])[math.ceil(.95*24)-1],1))))
