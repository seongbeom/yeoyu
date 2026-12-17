"""Isolated dashboard lock, synthetic pressure and fixed hook responses. No model calls."""
import fcntl
import json
from pathlib import Path
import plistlib
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
version = plistlib.loads((root / "Info.plist").read_bytes())["CFBundleShortVersionString"]
with tempfile.TemporaryDirectory() as folder:
    home = Path(folder)
    archive = root / f"dist/YEOYU-{version}.zip"
    subprocess.run(["ditto", "-x", "-k", archive, home], check=True)
    app = home / "Test's Tools"
    (home / "Yeoyu").rename(app)
    state = home / "Library/Application Support/Yeoyu"
    env = dict(HOME=str(home), PATH="/usr/bin:/bin", CARGO_BUILD_JOBS="7")
    sandbox = ["/usr/bin/sandbox-exec", "-p", "(version 1) (allow default) (deny network*)"]
    project = home / "work"
    project.mkdir()
    marker = "EXAMPLE_INPUT_MUST_NOT_REACH_LEDGER"
    def run(*args):
        return subprocess.check_output([*sandbox, app / "yeoyu", *args],
                                       env=env, cwd=project, input=marker, text=True, timeout=15)

    assert json.loads(run("policy"))["mode"] == "off"
    assert not state.exists()
    run("check")
    ledger = state / "ledger-v1.json"
    with (state / "dashboard.lock").open("w") as dashboard:
        fcntl.flock(dashboard, fcntl.LOCK_EX)
        def simulate():
            # Reset only this disposable state to obtain a fresh monotonic timestamp.
            ledger.unlink()
            run("check")
            obj = json.loads(ledger.read_text())
            obj["state"]["samples"][-1]["pressure"] = 4
            ledger.write_text(json.dumps(obj))
        simulate()
        assert json.loads(run("policy"))["mode"] == "hold"
        assert json.loads(run("protect", "omp"))["block"]
        assert json.loads(run("protect", "build"))["hookSpecificOutput"]["permissionDecision"] == "deny"
        (project / ".git").mkdir()
        for name, directory in (("codex", ".codex"), ("agy", ".agents")):
            run(name + "-protect-enable")
            config = json.loads((project / directory / "hooks.json").read_text())
            event = config["yeoyu" if name == "agy" else "hooks"]["PreToolUse"][0]
            assert event["matcher"] == ("^invoke_subagent$" if name == "agy" else "^(Agent|spawn_agent)$")
            command = event["hooks"][0]["command"]
            assert command.endswith(" </dev/null")
            result = json.loads(subprocess.check_output([*sandbox, "/bin/sh", "-c", command],
                                cwd=project, env=env, input=marker, text=True, timeout=4))
            if name == "agy":
                assert result["decision"] == "deny"
            else:
                assert result["hookSpecificOutput"]["permissionDecision"] == "deny"
            run(name + "-protect-disable")
        assert json.loads(ledger.read_text())["state"]["guardHolds"] == 4
        simulate()
        for name, directory, matcher in (("codex", ".codex", "^Bash$"), ("agy", ".agents", "^run_command$")):
            run(name + "-shell-enable")
            config = json.loads((project / directory / "hooks.json").read_text())
            hooks = config["yeoyu" if name == "agy" else "hooks"]["PreToolUse"]
            assert len(hooks) == 2 and hooks[1]["matcher"] == matcher
            command = hooks[1]["hooks"][0]["command"]
            assert command.endswith(" </dev/null")
            result = json.loads(subprocess.check_output([*sandbox, "/bin/sh", "-c", command],
                                cwd=project, env=env, input=marker, text=True, timeout=4))
            if name == "agy":
                assert result["decision"] == "deny"
            else:
                assert result["hookSpecificOutput"]["permissionDecision"] == "deny"
            run(name + "-shell-disable")
        summary = json.loads(ledger.read_text())["state"]
        assert summary["guardHolds"] == 2
        assert summary["guardResults"] == {name: {"allows": 0, "holds": 1} for name in ("codex", "agy")}
        assert marker not in ledger.read_text()
        run("off")
        assert run("protect", "build") == ""
        simulate()
    assert run("protect", "agent") == ""
    ledger.unlink()
    stub = home / "omp"
    stub.write_text("""#!/bin/sh
set -eu
test "$1" = --extension
test -f "$2"
test "$CARGO_BUILD_JOBS" = 7
test "$CMAKE_BUILD_PARALLEL_LEVEL" -ge 1
test "$CTEST_PARALLEL_LEVEL" = "$CMAKE_BUILD_PARALLEL_LEVEL"
grep -q "toolName !== 'task'" "$2"
printf '%s' "$2"
""")
    stub.chmod(0o700)
    extension = run("agent", "omp", "--workers", "--protect", "--executable", str(stub))
    assert extension.endswith(".ts") and not Path(extension).exists()
    assert marker not in ledger.read_text() and str(home) not in ledger.read_text()
    print("Isolated policy, 6 deny responses, app-off pass, worker defaults and omp cleanup OK")
