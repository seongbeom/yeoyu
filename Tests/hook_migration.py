"""Replay a prior single-handler installation with no live tools or user settings."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

old, new = (Path(x).resolve(strict=True) for x in sys.argv[1:])
with tempfile.TemporaryDirectory() as tmp:
    home = Path(tmp).resolve()
    cli = home / "MacOS/orm"
    cli.parent.mkdir()
    (home / "Frameworks").symlink_to(old.parent.parent / "Frameworks")
    env = {"HOME": str(home), "PATH": "/usr/bin:/bin"}

    def install(path):
        shutil.copy2(path, home / "staging")
        os.replace(home / "staging", cli)

    def run(*args):
        return subprocess.check_output([cli, "connect", *args], env=env, cwd=home, timeout=5)

    files = {"claude": ".claude/settings.json", "codex": ".codex/hooks.json",
             "agy": ".gemini/config/hooks.json", "omp": ".omp/agent/extensions/yeoyu-guard.ts"}
    original = b'{ "existing": [1, 2] }\n'
    install(old)
    for tool, file in files.items():
        if tool != "omp":
            (home / file).parent.mkdir(parents=True, exist_ok=True)
            (home / file).write_bytes(original)
        assert run("enable", tool, "--confirm").strip() == b"installed"
    before = {key: (home / file).read_bytes() for key, file in files.items()}
    install(new)
    assert set(json.loads(run("status")).values()) == {"outdated"}
    for tool, file in files.items():
        path = home / file
        assert path.read_bytes() == before[tool]
        assert run("repair", tool, "--confirm").strip() == b"installed"
        assert path.read_bytes() != before[tool]
        if tool == "claude":
            rules = json.loads(path.read_bytes())["hooks"]["PreToolUse"][1]["hooks"]
            assert len(rules) == 1 and rules[0]["timeout"] == 15
            assert "claude-single-build </dev/null" in rules[0]["command"]
        assert run("disable", tool, "--confirm").strip() == b"off"
        assert not path.exists() if tool == "omp" else path.read_bytes() == original
    print("Previous single handler -> candidate: four opt-in migrations and exact restoration OK")
