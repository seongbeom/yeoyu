"""Low-load, private shared-budget trial. No real model, user settings or hooks."""
import ctypes
import fcntl
import json
from pathlib import Path
import shlex
import statistics
import subprocess
import sys
import tempfile
import time
from itertools import permutations

root = Path(__file__).resolve().parents[1]
coverage = "--coverage" in sys.argv
paths = [arg for arg in sys.argv[1:] if arg != "--coverage"]
cli = Path(paths[0]).resolve() if paths else root / "dist/Yeoyu/yeoyu"
names = ["codex", "claude", "agy"]


def until(check, timeout=7):
    end = time.clock_gettime(time.CLOCK_MONOTONIC) + timeout
    while time.clock_gettime(time.CLOCK_MONOTONIC) < end:
        if check():
            return
        time.sleep(.025)
    raise AssertionError("Timed out waiting for " + check.__name__)


lib = ctypes.CDLL("/usr/lib/libproc.dylib")


def footprint(hosts):
    # Darwin rusage_info_v2 begins with a 16-byte UUID, then user time,
    # system time, idle wakeups, interrupt wakeups, pageins, wired bytes,
    # resident bytes and physical footprint. Walk only the disposable trees.
    pending = [p.pid for p in hosts if p.poll() is None]
    seen = set()
    total = 0
    while pending:
        pid = pending.pop()
        if pid in seen:
            continue
        seen.add(pid)
        children = (ctypes.c_int * 32)()
        if lib.proc_listchildpids(pid, children, ctypes.sizeof(children)) > 0:
            pending.extend(n for n in children if n > 0)
        usage = (ctypes.c_uint64 * 32)()
        if lib.proc_pid_rusage(pid, 2, ctypes.byref(usage)) == 0:
            total += usage[9]
    return total / (1024 * 1024)


def trial(home, guarded):
    linked = {"claude"} if guarded == "one" else (set(names) if guarded else set())
    env = dict(HOME=str(home), PATH="/usr/bin:/bin", OMP_NUM_THREADS="7")
    home.joinpath(".zshenv").write_text("export CHECK_INIT=ok\n")
    folder = home / "Library/Application Support/Yeoyu"
    ledger = folder / "ledger-v1.json"

    def call(*args):
        return subprocess.check_output([cli, *args], env=env, cwd=home, timeout=8)

    def read():
        return json.loads(ledger.read_text())["state"]

    def set_budget(count):
        # Obtain a fresh system uptime without modifying anyone else's state.
        clockdir = home / f"tick{count}"
        call("--state-dir", clockdir, "check")
        now = json.loads((clockdir / ledger.name).read_text())["state"]["samples"][-1]["time"]
        with (folder / "lock").open("r") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            doc = json.loads(ledger.read_text())
            state = doc["state"]
            state.update(capacity=count, critical=0 if count else 2, streak=0 if count else 2,
                         calm=4, memoryRecovery=0, memoryBudget=1024 * count * 2)
            state["samples"][-1].update(cpu=20, pressure=1 if count else 4, spare=9,
                                        time=now, heat=0, disk=40)
            temp = folder / "new"
            temp.write_text(json.dumps(doc))
            temp.replace(ledger)

    call("check")
    set_budget(4)
    (home / "tiny.py").write_text("""
from pathlib import Path
import time, sys, os
name = sys.argv[1]
assert os.environ["OMP_NUM_THREADS"] == "7"
if name == "claude":
    assert os.environ["CHECK_INIT"] == "ok"
Path(name + ".entered").write_text(str(time.clock_gettime(time.CLOCK_MONOTONIC)))
data = bytearray(16 * 1024 * 1024)
Path(name + ".start").write_text(str(os.getpid()))
Path(name + ".allocated").write_text(str(time.clock_gettime(time.CLOCK_MONOTONIC)))
time.sleep(.52)
Path(name + ".end").write_text(str(time.clock_gettime(time.CLOCK_MONOTONIC)))
""")
    hosts = []
    for name in names:
        stub = home / name
        stub.write_text("""#!/usr/bin/python3
import subprocess, sys, time
from pathlib import Path
name = Path(sys.argv[0]).name
Path(name + ".ready").touch()
deadline = time.clock_gettime(time.CLOCK_MONOTONIC) + 9
while not Path("go").exists() and time.clock_gettime(time.CLOCK_MONOTONIC) < deadline:
    time.sleep(.02)
assert Path("go").exists()
shell = "/bin/zsh" if name == "claude" else "/bin/bash"
sys.exit(subprocess.call([shell, "-c", "/usr/bin/python3 -IS tiny.py " + name + " private-canary"]))
""")
        stub.chmod(0o700)
        args = ([cli, "agent", name, "--workers", "--guard-shells", "--executable", stub]
                if name in linked else [stub])
        hosts.append(subprocess.Popen(args, cwd=home, env=env, stdin=subprocess.DEVNULL))
    until(lambda: len(list(home.glob("*.ready"))) == 3)
    set_budget(0)
    start = time.clock_gettime(time.CLOCK_MONOTONIC)
    (home / "go").touch()
    whole = footprint(hosts)
    if guarded and not coverage:
        until(lambda: sum(j.get("shellTask", False) and "started" not in j
                          for j in read()["jobs"]) == 3)
        whole = max(whole, footprint(hosts))
        assert not list(home.glob("*.start"))
        set_budget(1)
    peak = rss = 0
    resumed = False

    while time.clock_gettime(time.CLOCK_MONOTONIC) - start < 9 and not all(p.poll() is not None for p in hosts):
        if coverage and not resumed and time.clock_gettime(time.CLOCK_MONOTONIC) - start >= .85:
            set_budget(1)
            resumed = True
        whole = max(whole, footprint(hosts))
        pids = [p.read_text() for p in home.glob("*.start") if not p.with_suffix(".end").exists()]
        if pids and all(pid.isdigit() for pid in pids):
            peak = max(peak, len(pids))
            result = subprocess.run(["/bin/ps", "-o", "rss=", "-p", ",".join(pids)],
                                    stdout=subprocess.PIPE, text=True)
            rss = max(rss, sum(map(int, result.stdout.split())) / 1024)
        time.sleep(.04)
    assert all(p.wait(timeout=2) == 0 for p in hosts)
    assert len(list(home.glob("*.end"))) == 3
    elapsed = time.clock_gettime(time.CLOCK_MONOTONIC) - start
    if coverage:
        # A late Python startup can miss an 850ms window even when unguarded.
        # Measure actual times; never require a particular baseline result.
        def timestamp(name, suffix):
            return float((home / (name + "." + suffix)).read_text())
        early = {n for n in names if timestamp(n, "entered") - start < .85}
        assert not early.intersection(linked)
        intervals = [(timestamp(n, "allocated"), timestamp(n, "end")) for n in names]
        peak = max(sum(a <= t < b for a, b in intervals) for t, _ in intervals)
        assert whole > 0
        call("status")
        assert not read()["jobs"]
        assert all(k not in ledger.read_text() for k in ("private-canary", "tiny.py", str(home)))
        assert read().get("shellStarted", 0) == len(linked)
        return dict(connected=len(linked), startedDuringPressure=len(early), peak=peak,
                    footprintMiB=round(whole, 2), seconds=round(elapsed, 3))
    print(f"guarded={guarded} workers={peak} child RSS={rss:.1f} MiB tree footprint={whole:.1f} MiB elapsed={time.clock_gettime(time.CLOCK_MONOTONIC)-start:.2f}s")
    assert peak == (1 if guarded else 3)
    if guarded:
        call("status")
        assert read()["shellStarted"] == 3 and read()["shellDelayed"] >= 2
        assert not read()["jobs"]
        set_budget(1)
        nested = shlex.quote(str(cli)) + " run job -- /usr/bin/true"
        call("supervise", "--", "/bin/bash", "-c", nested)
        assert read()["shellStarted"] == 4
        env.update(ZDOTDIR=str(home), BASH_ENV=str(home / ".zshenv"))
        for shell in ["/bin/zsh", "/bin/bash"]:
            call("supervise", "--", shell, "-c", 'test "$CHECK_INIT" = ok')
        assert read()["shellStarted"] == 4
        assert all(text not in ledger.read_text() for text in [str(home), "private-canary", "tiny.py"])
    return rss


if __name__ == "__main__" and coverage:
    # All six orders balance startup/cache effects. Only the disposable
    # scheduler sees the pressure. No third-party plugin runs in this test.
    results = []
    for order in permutations((False, "one", True)):
        for mode in order:
            with tempfile.TemporaryDirectory() as tmp:
                result = trial(Path(tmp), mode)
                print(json.dumps(result), flush=True)
                results.append(result)
    for n in (0, 1, 3):
        runs = [row for row in results if row["connected"] == n]
        print("median", json.dumps({k: statistics.median(row[k] for row in runs)
                                    for k in runs[0]}))
elif __name__ == "__main__":
    with tempfile.TemporaryDirectory() as a, tempfile.TemporaryDirectory(prefix="test ' ") as b:
        normal = trial(Path(a), False)
        protected = trial(Path(b), True)
        assert 0 < protected < normal
