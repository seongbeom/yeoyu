"""Run with paths to the 2.18.0 and candidate ZIP installations' yeoyu executables.

Use --debug for a small cached-handler replay without any release downloads.
The two-path mode exercises a real upgrade in a private HOME. No Claude account, model or user
command runs. Simulate an older host that dispatches every rule for one event.
"""
from concurrent.futures import ThreadPoolExecutor
import fcntl
import json
import os
from pathlib import Path
import shlex
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory
import time

debug = sys.argv[1:] == ["--debug"]
if debug:
    candidate = (Path(__file__).resolve().parents[1] / ".build/debug/orm").resolve(strict=True)
    old = candidate
else:
    old, candidate = (Path(arg).resolve(strict=True) for arg in sys.argv[1:])
with TemporaryDirectory() as temp:
    home = Path(temp)
    env = {"HOME": temp, "PATH": "/usr/bin:/bin"}
    cli = home / "MacOS/orm"
    cli.parent.mkdir()
    if not debug:
        (home / "Frameworks").symlink_to(old.parent.parent / "Frameworks")
    state = home / "Library/Application Support/Yeoyu"
    ledger = state / "ledger-v1.json"

    def install(binary):
        staged = home / "next"
        shutil.copy2(binary, staged)
        os.replace(staged, cli)

    def run(*args):
        return subprocess.check_output([cli, *args], env=env, cwd=home, timeout=5)

    def handlers():
        settings = json.loads((home / ".claude/settings.json").read_bytes())
        return settings["hooks"]["PreToolUse"][1]["hooks"]

    def reset(pressure=2):
        ledger.unlink(missing_ok=True)
        run("check")
        data = json.loads(ledger.read_bytes())
        data["state"]["samples"][-1].update(pressure=pressure, cpu=49, spare=9.4, disk=80, heat=0)
        data["state"].update(memoryRecovery=0, critical=0, streak=0, calm=5, capacity=3, memoryBudget=4096)
        ledger.write_text(json.dumps(data))

    def fire(label, hooks, expected, command="cd client && KEY= MODE=dev npx vite build --outDir tmp", *, denials=None):
        payload = json.dumps({"tool_input": {"command": command}}).encode()
        # Start all shells together, then let them invoke the fixed hooks.
        jobs = []
        try:
            for item in hooks:
                jobs.append(subprocess.Popen(
                    ["/bin/sh", "-c", "read -r ready; " + item["command"]],
                    stdin=subprocess.PIPE, stdout=subprocess.PIPE, env=env, cwd=home))
            start = time.monotonic()
            for job in jobs:
                job.stdin.write(b"go\n" + payload)
                job.stdin.close()
            for job in jobs:
                assert job.wait(timeout=15) == 0
            replies = [job.stdout.read() for job in jobs]
        finally:
            for job in jobs:
                if job.poll() is None:
                    job.terminate()
                job.wait(timeout=15)
        counters = json.loads(ledger.read_bytes())["state"].get("guardResults", {}).get("claude", {})
        actual = (counters.get("allows", 0), counters.get("holds", 0))
        print(label, "hooks", len(hooks), "elapsed", round(time.monotonic()-start, 3),
              "allowed/held", actual, "denials", sum(map(bool, replies)))
        assert actual == expected and sum(map(bool, replies)) == (expected[1] if denials is None else denials)
        assert b"KEY=" not in ledger.read_bytes() and b"vite build" not in ledger.read_bytes()

    install(old)
    run("connect", "enable", "claude", "--confirm")
    if debug:
        # Model an already open host. Only the fixed category reaches the CLI.
        command = shlex.quote(str(cli)) + " protect claude-build </dev/null"
        before = [{"command": command}] * 4
    else:
        before = handlers()
        assert len(before) == 32
    reset()
    with (state / "dashboard.lock").open("w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        if not debug:
            fire("2.18.0", before, (1, 31))
            install(candidate)
            assert json.loads(run("connect", "status"))["claude"] == "repair"
            assert handlers() == before
            assert run("connect", "repair", "claude", "--confirm").strip() == b"installed"
        after = handlers()
        assert len(after) == 1
        reset()
        fire("cached rules after repair", before, (1, 0))
        reset()
        fire("repaired Vite", after, (1, 0))
        reset()
        # No live measurements. Simulate the dashboard refreshing its sample
        # while a second, independent build waits for the first slot to expire.
        def update_fixture(delay, *, expected_start=False, **changes):
            time.sleep(delay)
            with (state / "lock").open("r+") as ledger_lock:
                fcntl.flock(ledger_lock, fcntl.LOCK_EX)
                data = json.loads(ledger.read_bytes())
                sample = data["state"]["samples"][-1]
                if expected_start:
                    assert data["state"]["guardAllows"] == 1
                sample.update(time=sample["time"] + delay, **changes)
                temp = ledger.with_suffix(".new")
                temp.write_text(json.dumps(data))
                temp.replace(ledger)

        with ThreadPoolExecutor(max_workers=1) as pool:
            started = time.monotonic()
            updater = pool.submit(update_fixture, 2, expected_start=True)
            fire("independent simultaneous builds", after * 2, (2, 0))
            updater.result()
            assert json.loads(ledger.read_bytes())["state"]["claudeRechecks"] == {"allows":1, "holds":0}
            assert 3.9 <= time.monotonic() - started < 8
            reset()
            data = json.loads(ledger.read_bytes())
            data["state"].update(memoryRecovery=1, memoryBudget=0)
            ledger.write_text(json.dumps(data))
            if not debug:
                def maintain_recovery():
                    for _ in range(5):
                        update_fixture(1.8)
                updater = pool.submit(maintain_recovery)
                started = time.monotonic()
                fire("persistent recovery timeout", after, (0, 1))
                updater.result()
                assert 9.9 <= time.monotonic() - started < 14
                reset()
                data = json.loads(ledger.read_bytes())
                data["state"].update(memoryRecovery=1, memoryBudget=0)
                ledger.write_text(json.dumps(data))
            updater = pool.submit(update_fixture, 0.8, pressure=4)
            fire("recovery becomes critical", after, (0, 1))
            updater.result()
            assert json.loads(ledger.read_bytes())["state"]["claudeRechecks"] == {"allows":0, "holds":1}
            assert "메모리 위험" in json.loads(ledger.read_bytes())["state"]["decisions"][-1]["detail"]
        reset(4)
        fire("critical memory", after, (0, 1))
        reset(4)
        fire("cached critical", before, (0, 1), denials=len(before))
        assert json.loads(ledger.read_bytes())["state"]["repeatedClaudeHolds"] == len(before) - 1
        reset(4)
        fire("light query", after, (0, 0), "pwd")
