"""Offline agent CLI fixtures. Never start a real model or edit an existing project."""
import json
import os
import plistlib
from pathlib import Path
import pty
import shlex
import subprocess
import tempfile
import time

root = Path(__file__).resolve().parents[1]
version = plistlib.loads((root / "Info.plist").read_bytes())["CFBundleShortVersionString"]
base = root / ".integration"
base.mkdir(exist_ok=True)
home = Path(tempfile.mkdtemp(dir=base))
subprocess.run(["ditto", "-x", "-k", root / f"dist/YEOYU-{version}.zip", home], check=True)
folder = home / "Team's Apps"
(home / "Yeoyu").rename(folder)
exe = folder / "yeoyu"
tools = home / ".local/bin"
tools.mkdir(parents=True)
project = home / "workspace's $(touch unexpected)"
(project / ".git").mkdir(parents=True)
env = dict(HOME=str(home), PATH=f"{tools}:/usr/bin:/bin")
prefix = ["/usr/bin/sandbox-exec", "-p", "(version 1) (allow default) (deny network*)", exe]

def run(*args, want=0):
    p = subprocess.run([*prefix, *args], env=env, cwd=project, capture_output=True,
                       text=True, timeout=22)
    assert p.returncode == want, (args[0], p.stderr)
    return p.stdout

agents = ["codex", "claude", "agy", "gemini", "cursor-agent", "copilot", "opencode", "aider"]
for tool in agents:
    path = tools / tool
    path.write_text("""#!/bin/sh
test -t 0 && test -t 1 && test -t 2 || exit 35
printf '%s\\n' "$@" > fixture-args
printf '%s' "${0##*/}" > ready
read answer
test "$answer" = "exit" || exit 36
""")
    path.chmod(0o700)

assert all(json.loads(run("agents")).values())
for name in ["codex","agy"]:
    spec = json.loads(run(name + "-hooks"))
    run(name + "-enable")
    directory = project / (".codex" if name == "codex" else ".agents")
    config = directory / "hooks.json"
    assert json.loads(config.read_text()) == spec
    if name == "agy":
        command = spec["yeoyu"]["SessionStart"][0]["command"]
        program, *options = shlex.split(command)
        assert Path(program).resolve() == exe.resolve() and options == ["hook", "agy-start"]
        msg = json.loads(run("hook","agy-start"))["injectSteps"][0]["systemMessage"]["systemMessage"]
        assert "YEOYU" in msg and str(home) not in msg
    run(name + "-disable")
    assert not config.exists()
    directory.rename(project / (name + "-backup"))
    directory.symlink_to(project / (name + "-backup"))
    run(name + "-enable",want=75)
    assert not config.exists()
assert not (home / ".gemini").exists()
assert not (home / ".codex").exists()
run("agent", "agy", "--claude-hooks", want=75)
run("agent", "codex", "--executable", str(tools / "agy"), want=75)
run("off")
assert run("hook","agy-start") == ""
run("on")

for name in agents:
    args = ["agent", name]
    if name == "claude":
        args.append("--claude-hooks")
    args.extend(["--executable", str(tools / name)])
    master, slave = pty.openpty()
    # A fresh private state avoids relying on sustained load on the host.
    state = home / ("probe-" + name)
    command = [*prefix, "--state-dir", str(state)]
    p = subprocess.Popen([*command, *args], env=env, cwd=project, stdin=slave, stdout=slave, stderr=slave)
    os.close(slave)
    try:
        ready = project / "ready"
        for _ in range(100):
            if ready.exists() and ready.read_text() == name:
                break
            time.sleep(0.05)
        assert ready.read_text() == name
        raw = (project / "fixture-args").read_text().splitlines()
        if name == "claude":
            assert raw[0] == "--settings" and json.loads(raw[1]) == json.loads(run("claude-settings"))
        else:
            assert raw == [""]
        def snapshot():
            return json.loads(subprocess.check_output([*command, "status"], cwd=project, env=env))
        lease = snapshot()["jobs"][0]
        assert lease["agent"] == name and lease["granted"] == 1
        if name == "agy":
            time.sleep(10.2)
            lease = snapshot()["jobs"][0]
            assert lease["detached"] and lease["granted"] == 0 and not lease["charge"]
        os.write(master,b"exit\n")
        assert p.wait(timeout=5) == 0
        assert not snapshot()["jobs"]
        data = (state / "ledger-v1.json").read_text()
        assert str(home) not in data and "PreToolUse" not in data and "unexpected" not in data
        print(name, "TTY input/output, startup, clean exit, no raw arguments OK", flush=True)
    finally:
        os.close(master)
assert not (project / "unexpected").exists()
assert not (home / ".claude").exists()
print("Codex and agy project create, archive and symlink protection OK")
