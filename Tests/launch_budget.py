"""Exercise real hook, CLI and Bash processes under one isolated memory budget."""
import fcntl
import json
from pathlib import Path
import shlex
import subprocess
import sys
import tempfile

root = Path(__file__).resolve().parents[1]
exe = root / (".build/debug/orm" if "--debug" in sys.argv else "dist/Yeoyu/yeoyu")
with tempfile.TemporaryDirectory() as temp:
    home = Path(temp)
    state = home / "Library/Application Support/Yeoyu"
    ledger = state / "ledger-v1.json"
    env = {"HOME": str(home), "PATH": "/usr/bin:/bin"}

    def run(*args, expect=0):
        reply = subprocess.run(["/usr/bin/sandbox-exec", "-p", "(version 1) (allow default) (deny network*)",
                                exe, *args], timeout=15, env=env, cwd=home, capture_output=True, text=True,
                               input="test-input-cannot-be-read")
        assert reply.returncode == expect, (args[0], reply.returncode, reply.stderr)
        return reply.stdout

    def seed(n, mib):
        ledger.unlink(missing_ok=True)
        run("check")
        data = json.loads(ledger.read_text())
        s = data["state"]
        s["samples"][-1].update(cpu=20, pressure=1, heat=0, spare=6, delta=0, disk=20)
        s.update(capacity=n, memoryBudget=mib, calm=4, streak=0, critical=0, memoryRecovery=0)
        ledger.write_text(json.dumps(data))

    run("check")
    with (state / "dashboard.lock").open("w") as dashboard:
        fcntl.flock(dashboard, fcntl.LOCK_EX)
        for slots, budget in [(1, 4096), (3, 1024)]:
            seed(slots, budget)
            assert run("protect", "claude-build") == ""
            assert json.loads(run("check"))["reserved"] == 1
            run("run", "job", "--timeout", "0", "--", "/usr/bin/touch", "unexpected", expect=75)
            assert not (home / "unexpected").exists()
            data = json.loads(ledger.read_text())
            data["state"]["guardStarts"][0] -= 5
            ledger.write_text(json.dumps(data))
            run("run", "job", "--timeout", "0", "--", "/usr/bin/true")
            assert not json.loads(run("status"))["jobs"]
        print("One preflight prevents duplicate CLI slot and memory grants, expiry releases both")

        seed(1, 1024)
        tool = home / "claude"
        tool.write_text("#!/bin/sh\nset -eu\n" + shlex.quote(str(exe)) +
                        " protect claude-build </dev/null >reply\n"
                        "test ! -s reply\n/bin/bash -c '/usr/bin/touch started'\n")
        tool.chmod(0o700)
        run("agent", "claude", "--guard-shells", "--executable", str(tool))
        raw = ledger.read_text()
        s = json.loads(raw)["state"]
        assert (home / "started").exists()
        assert s["guardAllows"] == 1 and not s.get("guardStarts") and not s["jobs"]
        assert s["shellStarted"] == 1 and not s.get("shellDelayed")
        assert "test-input-cannot-be-read" not in raw and "touch started" not in raw
        print("One-slot host startup → preflight → Bash handoff, one start and no duplicate wait")
