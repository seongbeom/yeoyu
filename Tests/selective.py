"""Small Bash/Zsh integration with a fake build tool and isolated synthetic pressure."""
import fcntl
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import time

root = Path(__file__).resolve().parents[1]
binary = root / (".build/debug/orm" if "--debug" in sys.argv else "dist/Yeoyu/orm")


def wait_for(predicate, timeout=8):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if predicate():
            return
        time.sleep(.05)
    raise AssertionError("Timed out waiting for " + predicate.__name__)


def exercise(home, shell):
    env = {"HOME": str(home), "PATH": f"{home}:/usr/bin:/bin"}
    state = home / "Library/Application Support/Yeoyu"
    ledger = state / "ledger-v1.json"
    (home / ".zshenv").write_text('export FIXTURE_INIT=ok\n')
    (home / "text").write_text("npm test\n")
    fake = home / "npm"
    fake.write_text('#!/bin/sh\n[ "$1" = test ] && [ "$2" = "private-placeholder" ] || exit 9\n'
                    'printf "done\\n" >> completed\nexit 17\n')
    fake.chmod(0o700)
    host = home / "host"
    host.write_text("""#!/bin/sh
set -eu
touch ready
while [ ! -e start ]; do /bin/sleep .03; done
"$1" -c 'grep "npm test" text > quick'
"$1" -c 'git --version > version'
"$1" -c 'cd . && npm test private-placeholder'
""")
    host.chmod(0o700)

    def pressure(high):
        tick = home / ("first" if high else "next")
        subprocess.check_output([binary, "--state-dir", tick, "check"], cwd=home, env=env)
        now = json.loads((tick / ledger.name).read_text())["state"]["samples"][-1]["time"]
        with (state / "lock").open("r") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            data = json.loads(ledger.read_text())
            s = data["state"]
            s["samples"][-1].update(cpu=25, pressure=4 if high else 1, delta=0, spare=8, time=now)
            s.update(streak=0, critical=0, calm=3, memoryBudget=4096, capacity=1, memoryRecovery=0)
            temp = state / "next"
            temp.write_text(json.dumps(data))
            temp.replace(ledger)

    def waiting():
        return any(j.get("shellTask") and "started" not in j for j in json.loads(ledger.read_text())["state"]["jobs"])

    child = subprocess.Popen([binary, "supervise", "--builds-only", "--", host, shell], env=env, cwd=home)
    try:
        wait_for((home / "ready").exists)
        pressure(True)
        (home / "start").touch()
        wait_for(waiting)
        assert (home / "quick").read_text().strip() == "npm test"
        assert (home / "version").read_text().startswith("git version")
        assert not (home / "completed").exists()
        time.sleep(.22)
    finally:
        (home / "start").touch(exist_ok=True)
        if ledger.exists():
            pressure(False)
        child.wait(timeout=10)
    assert child.returncode == 17
    assert (home / "completed").read_text() == "done\n"
    doc = ledger.read_text()
    assert "private-placeholder" not in doc and "npm test" not in doc
    s = json.loads(doc)["state"]
    assert not s["jobs"] and s["shellStarted"] == s["shellDelayed"] == 1
    print(shell, "two queries passed, one build delayed, exit status preserved, leases returned")


for shell in ("/bin/bash", "/bin/zsh"):
    with tempfile.TemporaryDirectory() as folder:
        exercise(Path(folder), shell)
