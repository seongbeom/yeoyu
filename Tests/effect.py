"""Bounded A/B using real child processes. Only the scheduler samples are synthetic."""
from concurrent.futures import ThreadPoolExecutor
import fcntl
import os
import statistics
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import time

exe = Path(__file__).resolve().parents[1] / "dist/Yeoyu/yeoyu"
with tempfile.TemporaryDirectory() as folder:
    home = Path(folder)
    env = {"HOME": folder, "PATH": "/usr/bin:/bin"}
    state = home / "Library/Application Support/Yeoyu"
    ledger = state / "ledger-v1.json"

    def spawn(*args):
        return subprocess.Popen(args, env=env, cwd=home, stdin=subprocess.DEVNULL,
                                stdout=subprocess.PIPE, text=True)

    def finish(child):
        out, _ = child.communicate(timeout=12)
        assert child.returncode == 0, child.returncode
        return out

    def run(*args):
        return json.loads(finish(spawn(exe, *args)))

    def fixture(capacity):
        ledger.unlink(missing_ok=True)
        run("check")
        obj = json.loads(ledger.read_text())
        sample = obj["state"]["samples"][-1]
        sample.update(cpu=45, pressure=1, heat=0, spare=8, delta=0, disk=12)
        obj["state"].update(capacity=capacity, memoryBudget=4096, calm=4, critical=0,
                            streak=0, reason="fixture")
        ledger.write_text(json.dumps(obj))

    # Two simultaneous pre-tool calls in distinct CLI processes, no tool input.
    run("check")
    with (state / "dashboard.lock").open("w") as dashboard:
        fcntl.flock(dashboard, fcntl.LOCK_EX)
        fixture(1)
        # A fresh sample alone must not appear live once the lock closes.
        obj = json.loads(ledger.read_text())
        obj["state"]["relief"] = dict(enabled=True, agents=1, active=0, lowered=1,
                                      restored=1, ended=0, failures=0, seconds=3.0,
                                      sample=obj["state"]["samples"][-1]["time"])
        ledger.write_text(json.dumps(obj))
        answers = [finish(p) for p in [spawn(exe, "protect", kind) for kind in ("build", "agent")]]
        assert answers.count("") == 1, answers
        decision = json.loads("".join(answers))["hookSpecificOutput"]
        assert decision["permissionDecision"] == "deny" and "5s" in decision["permissionDecisionReason"]
        effect = run("effect")
        assert effect["monitor"] and effect["workers"]["restored"] == 1
        assert effect["guardAllows"] == effect["guardHolds"] == 1
        print("Concurrent preflight: one pass, one hold. No host retry assumed.")
    assert not run("effect")["monitor"]

    # CPU time and RSS come from the workers, with peak combined RSS sampled
    # independently by PID. No machine-wide benchmark or model connections.
    worker = home / "worker.py"
    worker.write_text("""
import json, os, resource, sys, time
from pathlib import Path
memory = bytearray(24 * 1024 * 1024)
for i in range(0, len(memory), 4096):
    memory[i] = 1
Path(sys.argv[1]+'.pid').write_text(str(os.getpid()))
time.sleep(0.55)
r = resource.getrusage(resource.RUSAGE_SELF)
Path(sys.argv[1]+'.done').write_text(json.dumps(r.ru_utime + r.ru_stime))
""")

    def restore(snapshot):
        ledger.unlink(missing_ok=True)
        run("check")
        obj = json.loads(ledger.read_text())
        # Keep this boot's clock and identity, replay the production policy's decisions.
        state_copy = {**snapshot, "samples": [s.copy() for s in snapshot["samples"]]}
        offset = obj["state"]["samples"][-1]["time"] - state_copy["samples"][-1]["time"]
        for sample in state_copy["samples"]:
            sample["time"] += offset
        obj["state"] = state_copy
        ledger.write_text(json.dumps(obj))
        return state_copy["samples"][-1]["time"]

    def wait_for_exit(children):
        for child in children:
            finish(child)
        return time.monotonic()

    def trial(label, cap):
        names = [label + i for i in ("1", "2")]
        commands = [[sys.executable, "-I", "-S", str(worker), name] for name in names]
        if isinstance(cap, dict):
            cap_time = restore(cap)
        elif cap:
            fixture(cap)
        start = time.monotonic()
        children = ([spawn(exe, "batch", "--max", "2", "--timeout", "5", "--",
                           *commands[0], ":::", *commands[1])] if cap
                    else [spawn(*cmd) for cmd in commands])
        peak_kib = peak_count = 0
        with ThreadPoolExecutor(max_workers=1) as pool:
            end = pool.submit(wait_for_exit, children)
            while not end.done():
                assert time.monotonic() - start < 12
                pids = [(home / (name + ".pid")).read_text() for name in names
                        if (home / (name + ".pid")).exists() and not (home / (name + ".done")).exists()]
                pids = [pid for pid in pids if pid.isdecimal()]
                if pids:
                    lines = subprocess.run(["/bin/ps", "-o", "rss=", "-p", ",".join(pids)],
                                           env=env, text=True, capture_output=True, timeout=3).stdout.split()
                    peak_count = max(peak_count, len(lines))
                    peak_kib = max(peak_kib, sum(map(int, lines)))
                time.sleep(0.04)
            elapsed = end.result() - start
        cpu = sum(json.loads((home / (name + ".done")).read_text()) for name in names)
        print(f"{label} workers={peak_count} peak_worker_RSS={peak_kib / 1024:.1f} MiB "
              f"worker_CPU={cpu:.3f}s elapsed={elapsed:.3f}s")
        if cap:
            status = run("check")
            assert status["reserved"] == status["waiting"] == 0
            assert folder not in ledger.read_text() and worker.name not in ledger.read_text()
            if isinstance(cap, dict):
                assert json.loads(ledger.read_text())["state"]["samples"][-1]["time"] == cap_time
        return peak_count, peak_kib, elapsed

    if sys.argv[1:] == ["--throughput"]:
        trace = home / "trace.json"
        subprocess.run(["swift", "test", "-j", "1", "--filter", "ThroughputTests"],
                       env=dict(os.environ, YEOYU_TEST_TRACE_PATH=str(trace)), cwd=exe.parents[2], check=True)
        states = json.loads(trace.read_text())
        phases = ["direct", "normal", "limited", "recovered"]
        results = {name: [] for name in phases}
        # Rotate each case through every position to spread warm-up costs.
        for i in range(len(phases)):
            for name in phases[i:] + phases[:i]:
                result = trial(f"{name}-{i}-", None if name == "direct" else states[name])
                assert result[0] == (1 if name == "limited" else 2) and result[1] > 0
                results[name].append(result)
        for name, rows in results.items():
            workers, rss, elapsed = map(statistics.median, zip(*rows))
            print(f"{name} median workers={workers:g} peak_worker_RSS={rss/1024:.1f} MiB elapsed={elapsed:.3f}s")
        sys.exit(0)

    base = trial("baseline", None)
    serial = trial("limited", 1)
    ready = trial("recovered", 2)
    assert (base[0], serial[0], ready[0]) == (2, 1, 2)
    assert 0 < serial[1] < base[1] * 0.8
    if sys.argv[1:] == ["--hosted-candidate"]:
        # The native policy was exercised by priority_host.py. Only a physical
        # release check may certify restoration for a published archive.
        print("Hosted candidate only. No release certification.")
        sys.exit(0)
    probe = run("doctor", "--priority")
    assert probe["normal"] == probe["restored"] == 31 and probe["background"] == 4
    assert probe["disconnectRestored"] and probe["staleSkipped"] and probe["simulatedPressureCycle"]
    print("Darwin priority & recovery:", probe)
