"""Measure one macOS app process without reading its arguments, title or environment."""
import argparse
import json
import statistics
import subprocess
import time


def sample(pid):
    # Only ask ps for resident KiB, cumulative CPU time and a reuse guard.
    result = subprocess.run(
        ["/bin/ps", "-p", str(pid), "-o", "rss=,time=,lstart="],
        capture_output=True, text=True, env={"LC_ALL": "C"}, timeout=3)
    if result.returncode or not result.stdout.strip():
        raise SystemExit("Process unavailable. Discard this trial.")
    kib, elapsed, birth = result.stdout.strip().split(maxsplit=2)
    days, _, clock = elapsed.rpartition("-")
    seconds = 0.0
    for part in clock.split(":"):
        seconds = seconds * 60 + float(part)
    return birth, seconds + 86400 * int(days or 0), int(kib) / 1024


def measure(pid, seconds):
    birth, initial, memory = sample(pid)
    start = time.monotonic()
    samples = [memory]
    for step in range(1, seconds + 1):
        time.sleep(max(0, start + step - time.monotonic()))
        identity, cpu, memory = sample(pid)
        if identity != birth or cpu < initial:
            raise SystemExit("Process changed. Discard this trial.")
        samples.append(memory)
    duration = time.monotonic() - start
    return {
        "durationSeconds": round(duration, 2),
        "meanCPUPercentOfOneCore": round(100 * (cpu - initial) / duration, 2),
        "medianResidentMiB": round(statistics.median(samples), 2),
        "maxSampledResidentMiB": round(max(samples), 2),
        "samples": len(samples),
    }


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("pid", type=int)
    parser.add_argument("--seconds", type=int, default=30)
    args = parser.parse_args()
    if args.pid <= 1 or not 5 <= args.seconds <= 600:
        parser.error("Specify a single app PID above 1 and a window of 5 to 600 seconds.")
    print(json.dumps(measure(args.pid, args.seconds)))
