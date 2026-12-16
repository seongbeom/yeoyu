"""Temporary projects, a fake agent and tiny build fixtures only. No network or real tool runs."""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

root = Path(__file__).resolve().parents[1]
base = root / ".integration"
base.mkdir(exist_ok=True)
exe = (Path(sys.argv[1]) if len(sys.argv) > 1 else root/"dist/Yeoyu/yeoyu").resolve()
prefix = ["sandbox-exec", "-p", "(version 1)(allow default)(deny network*)", str(exe)]
with tempfile.TemporaryDirectory(dir=base) as tmp:
    home = Path(tmp)
    project = home / "team's $(touch unexpected)"
    other = home / "other"
    tools = home / "tools"
    state = home / "private state"
    for p in [project, other]:
        (p / ".git").mkdir(parents=True)
    tools.mkdir()
    env = dict(HOME=tmp, PATH=f"{tools}:/usr/bin:/bin", TEST_MARKER="never-collect-this")
    def run(*args, want=0, cwd=project):
        p = subprocess.run([*prefix, "--state-dir", state, *args], cwd=cwd, env=env,
                           capture_output=True, text=True, timeout=18)
        assert p.returncode == want, (p.returncode, p.stderr, p.stdout)
        return p.stdout.strip()
    assert json.loads(run("doctor", "--probe")) == {"pathProbe":True, "simulatedPlan":True}
    assert not state.exists()
    def stub(name, script):
        path = tools / name
        path.write_text("#!/bin/sh\nset -eu\n" + script + "\n")
        path.chmod(0o700)
    for tool in ["swift", "cargo", "npm", "pnpm"]:
        stub(tool, """
test -z "${YEOYU_BUILD_SCOPE-}" || exit 71
printf '%s\\n' "$@"
if [ "$1" = check ]; then exit 31; fi
if [ "$1" = run ]; then swift build --nested; fi
""")
    stub("codex", """
test -z "${YEOYU_BUILD_SCOPE-}"
swift test
""")
    assert run("agent","codex","--auto-builds") == "test"
    assert json.loads(run("doctor"))["learnedProfiles"] == 0
    stub("shell-fixture", """
test -d "$YEOYU_BUILD_SCOPE"
printf '%s' "$YEOYU_BUILD_SCOPE" > scope
swift build
swift test -j 7 '$(touch unexpected)' ':::' 'literal-marker'
cargo --version
npm run build
pnpm test
""")
    raw = run("guard", "--", "shell-fixture")
    assert raw.splitlines()[:2] == ["build", "-j"] and int(raw.splitlines()[2]) >= 1, raw
    assert raw.splitlines()[3:] == ["test","-j","7","$(touch unexpected)",":::","literal-marker",
                                   "--version","run","build","build","--nested","test"], raw
    assert not (project/"unexpected").exists()
    assert not Path((project/"scope").read_text()).exists()
    assert not json.loads(run("status"))["jobs"]
    assert json.loads(run("doctor"))["learnedProfiles"] == 4
    assert json.loads(run("plan","build","--","swift","build"))["learned"]
    assert not json.loads(run("plan","build","--","swift","build",cwd=other))["learned"]
    assert not json.loads(run("plan","build","--","swift","test"))["learned"]
    assert run("build", "--max","1","--","cargo","build") == "build\n-j\n1"
    run("build","--","cargo","check",want=31)
    assert not json.loads(run("plan","build","--","cargo","check"))["learned"]
    assert not json.loads(run("status"))["jobs"]
    run("build","--","npm","install",want=75)
    run("off")
    assert run("build","--","swift","build") == "build"
    run("on")
    assert json.loads(run("plan","build","--","swift","build"))["recentSamples"] == 1
    def guarded(script):
        return run("guard", "--", "/bin/sh", "-c", script, str(exe), str(state))
    assert json.loads(guarded('"$0" --state-dir "$1" doctor'))["scoped"] == ["swift","cargo","npm","pnpm"]
    check = json.loads(guarded('swift build >/dev/null; "$0" --state-dir "$1" doctor'))
    assert check["sessions"] == [{"agent":"세션", "requests":1}]
    assert guarded('"$0" --state-dir "$1" run -- swift build') == "build"
    assert run("chain", "--max", "1", "--", "swift", "build", ":::", "swift", "test") == "build\n-j\n1\ntest\n-j\n1"
    assert run("chain", "--", "cargo", "check", ":::", "swift", "build",want=31).startswith("check")
    assert run("chain", "--", "swift", "build", ":::", "npm", "install",want=75) == ""
    print("Scoped diagnostic, explicit wrapper and sequential dependencies OK")
    data = (state/"ledger-v1.json").read_text()
    for marker in (str(home),project.name,"literal-marker","never-collect-this","unexpected","--nested"):
        assert marker not in data, marker
    print("Agent commands remain direct, explicit shell scheduling, nested bypass, argv, exit status, project history, cleanup and privacy OK")

    stub("swift", """
if ! mkdir guard; then exit 42; fi
printf 'start\\n' >> events
/bin/sleep .45
printf 'end\\n' >> events
rmdir guard
""")
    cmd = [*prefix,"--state-dir",state,"build","--max","1","--","swift","build"]
    jobs = [subprocess.Popen(cmd,env=env,cwd=project,stderr=subprocess.PIPE) for _ in range(2)]
    for p in jobs:
        assert p.wait(timeout=18) == 0, p.stderr.read()
    assert (project/"events").read_text() == "start\nend\nstart\nend\n"
    assert not json.loads(run("status"))["jobs"]
    print("Same-project build exclusion and release OK")
