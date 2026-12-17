"""Optional test with actual host telemetry and a private, unmodified ledger."""
import json
from pathlib import Path
import subprocess
import tempfile
import time

cli = Path(__file__).resolve().parents[1] / "dist/Yeoyu/yeoyu"
with tempfile.TemporaryDirectory() as tmp:
    args = dict(cwd=tmp, env=dict(HOME=tmp, PATH="/usr/bin:/bin"), stdin=subprocess.DEVNULL)

    def read(action):
        return json.loads(subprocess.check_output([cli, action], **args, timeout=4))

    # The minimum is a declaration. No RAM is allocated to simulate pressure.
    sample = read("check")
    budget = sample["memoryMiB"]
    if budget < 2048 or sample["capacity"] < 2:
        raise SystemExit("Need two available slots and 2 GiB of scheduling budget.")
    print("Initial budget", budget, "MiB, slots", sample["capacity"])
    for weight, target in [(0.60, 1), (0.30, 2)]:
        declared = int(budget * weight)
        started = time.monotonic()
        pair = subprocess.Popen([cli, "batch", "--memory-mib", str(declared), "--timeout", "4",
                                 "--", "/bin/sleep", "0.45", ":::", "/bin/sleep", "0.45"], **args)
        try:
            peak = 0
            while pair.poll() is None:
                peak = max(peak, read("check")["reserved"])
                time.sleep(0.05)
                assert time.monotonic() - started < 12
        finally:
            pair.wait(timeout=10)
        assert pair.returncode == 0 and peak == target, (pair.returncode, peak, target)
        final = read("check")
        assert final["reserved"] == final["waiting"] == 0
        print("Declared per worker", declared, "MiB, peak slots", peak,
              "elapsed", round(time.monotonic() - started, 2), "s, released all")
    assert not read("status")["jobs"]
