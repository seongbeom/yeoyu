"""Verify opt-path stability and explicit repair in a private, simulated Cellar."""
import fcntl
import json
from pathlib import Path
import shutil
import subprocess
from tempfile import TemporaryDirectory

candidate = Path(".build/debug/orm").resolve(strict=True)
with TemporaryDirectory() as tmp:
    home = Path(tmp).resolve()
    env = {"HOME": str(home), "PATH": "/usr/bin:/bin"}
    config = home / ".claude/settings.json"
    config.parent.mkdir(mode=0o700)
    original = b'{ "note" : "keep this" }\n'
    config.write_bytes(original)
    old, new = (home / "Cellar/yeoyu" / name for name in ("1", "2"))
    for prefix in (old, new):
        app = prefix / "Yeoyu.app/Contents/MacOS/orm"
        app.parent.mkdir(parents=True)
        shutil.copy2(candidate, app)
        (prefix / "bin").mkdir()
        (prefix / "bin/yeoyu").symlink_to("../Yeoyu.app/Contents/MacOS/orm")
    link = home / "opt/yeoyu"
    link.parent.mkdir()
    link.symlink_to(old)
    cli = link / "bin/yeoyu"

    def run(*args, ok=True, exe=cli):
        reply = subprocess.run([exe, *args], env=env, cwd=home, capture_output=True, timeout=6)
        assert (reply.returncode == 0) == ok, args
        return reply.stdout.strip()

    run("connect", "enable", "claude", "--confirm")
    saved = config.read_bytes()
    assert b"/opt/yeoyu/bin/yeoyu" in saved and b"Cellar" not in saved
    link.unlink()
    link.symlink_to(new)
    old.rename(home / "removed")
    assert json.loads(run("connect", "status"))["claude"] == "installed"
    assert config.read_bytes() == saved
    run("check")
    folder = home / "Library/Application Support/Yeoyu"
    ledger = folder / "ledger-v1.json"
    with (folder / "dashboard.lock").open("w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        data = json.loads(ledger.read_bytes())
        data["state"]["samples"][-1].update(pressure=4, cpu=30, spare=1, heat=0, disk=40)
        ledger.write_text(json.dumps(data))
        handler = json.loads(saved)["hooks"]["PreToolUse"][1]["hooks"][0]["command"]
        reply = subprocess.check_output(["/bin/sh", "-c", handler], cwd=home, env=env, timeout=5,
                                        input=b'{"tool_input":{"command":"npm run build"}}')
        assert json.loads(reply)["hookSpecificOutput"]["permissionDecision"] == "deny"
    run("connect", "relink", "claude", "--confirm", ok=False)
    relocated = home / "Moved App"
    shutil.copy2(candidate, relocated)
    assert json.loads(run("connect", "status", exe=relocated))["claude"] == "moved"
    run("connect", "relink", "claude", exe=relocated, ok=False)
    run("connect", "repair", "claude", "--confirm", exe=relocated, ok=False)
    config.write_bytes(saved + b" ")
    run("connect", "relink", "claude", "--confirm", exe=relocated, ok=False)
    assert config.read_bytes() == saved + b" "
    config.write_bytes(saved)
    assert run("connect", "relink", "claude", "--confirm", exe=relocated) == b"installed"
    assert b"/Moved App" in config.read_bytes()
    run("connect", "disable", "claude", "--confirm", exe=relocated)
    assert config.read_bytes() == original
    print("Homebrew opt swap, critical pressure, explicit relink and lossless restore OK")
