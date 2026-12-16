"""Isolated CLI and optional offline tool tests. Run after ./build.sh."""
import concurrent.futures
import json
import os
from pathlib import Path
import shlex
import shutil
import signal
import subprocess
import sys
import tempfile
import time
import uuid

root = Path(__file__).resolve().parents[1]
base = root / ".integration"
base.mkdir(exist_ok=True)
work = Path(tempfile.mkdtemp(dir=base))
exe = str(root / "dist" / "Yeoyu" / "orm")
cli = [exe, "--state-dir", str(work / "state")]


def run(*args, want=0, cwd=work, stdin=None):
    p = subprocess.run([*cli, *args], input=stdin, cwd=cwd, text=True,
                       capture_output=True, timeout=25)
    assert p.returncode == want, (args, p.returncode, p.stderr)
    return p.stdout.strip()


def status():
    return json.loads(run("status"))


def manual(i):
    return json.loads(run("request", "--pid", str(os.getpid()), "--max", "2", "--id", ids[i]))


# The shared file offset catches even one byte read by a legacy hook.
for mode in ("bash", "start", "agy-start"):
    with tempfile.TemporaryFile(dir=work) as event:
        event.write(b'{"tool_input":{"command":"synthetic-only"}}')
        event.seek(0)
        result = subprocess.run([*cli, "hook", mode], stdin=event, cwd=work,
                                capture_output=True, timeout=10, check=True)
        assert event.tell() == 0 and b"synthetic-only" not in result.stdout + result.stderr
        if mode == "bash":
            assert not result.stdout
        else:
            assert b"YEOYU" in result.stdout
print("session advice and legacy hooks leave stdin untouched")

ids = [str(uuid.uuid4()) for _ in range(7)]
with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:
    leases = list(pool.map(manual, [0, 0, 1, 2, 3, 4, 5, 6]))
assert leases[0]["id"] == leases[1]["id"]
s = status()
assert len(s["jobs"]) == len(ids)
assert sum(j["granted"] for j in s["jobs"]) <= s["capacity"]
assert sum(j["charge"] for j in s["jobs"]) <= s["memoryBudget"]
assert json.loads(run("renew", ids[0], "--boundary"))["id"] == ids[0].upper()
print("concurrent leases", len(ids), "capacity", s["capacity"], "grants",
      [j["granted"] for j in s["jobs"]])
# A full queue must not delay explicitly lightweight commands.
latencies = []
for _ in range(20):
    start = time.perf_counter()
    run("run", "light", "--", "/usr/bin/true")
    latencies.append((time.perf_counter() - start) * 1000)
print("light p95 ms", round(sorted(latencies)[18], 2))
run("run", "job", "--timeout", "0", "--", "/usr/bin/true", want=75)
waiting = subprocess.Popen(cli + ["run", "job", "--", "/bin/sleep", "0.2"], stderr=subprocess.PIPE)
time.sleep(0.18)
waiting.send_signal(signal.SIGINT)
assert waiting.wait(timeout=4) == 130
assert len(status()["jobs"]) == len(ids)
for token in ids:
    run("release", token)
assert not status()["jobs"]
run("run", "job", "--", "/usr/bin/false", want=1)
run("run", "job", "--", "/no/such/tool", want=126)
literal = "$(touch should-not-exist);secret-marker"
assert run("run", "job", "--", "/bin/echo", literal) == literal
assert not (work / "should-not-exist").exists()
assert "secret-marker" not in (work / "state/ledger-v1.json").read_text()
assert not status()["jobs"]
# Only the synthetic wrapper started here is killed. Its child exits unaided.
p = subprocess.Popen(cli + ["run", "job", "--", "/bin/sleep", "1.0"], stderr=subprocess.PIPE)
time.sleep(0.25)
assert status()["jobs"][0]["children"]
p.kill()
p.wait(timeout=2)
assert status()["jobs"][0]["orphan"]
time.sleep(1.1)
assert not status()["jobs"]
start = time.perf_counter()
with concurrent.futures.ThreadPoolExecutor(max_workers=3) as pool:
    list(pool.map(lambda _: run("run", "job", "--", "/bin/sleep", "0.15"), range(3)))
print("3 x 150 ms total ms", round((time.perf_counter() - start)*1000))
assert not status()["jobs"]
out = run("batch", "--max", "1", "--", "/bin/echo", "a", ":::", "/bin/echo", "b")
assert out == "a\nb"
assert not status()["jobs"]
run("off")
assert not run("hook", "start")
run("on")
assert "SessionStart" in run("hook", "start")
print("cancel, timeout, crash, failure, literal argv, batch, off/on OK")

# Between synchronous requests, inject deterministic capacity changes into a
# private fixture only. A live fixed allocation must not be reclaimed early.
cli[-1] = str(work / "boundary")
token = str(uuid.uuid4())
lease = json.loads(run("request", "--id", token, "--pid", str(os.getpid())))
assert lease["granted"] > 0
ledger = work / "boundary/ledger-v1.json"
def capacity(n):
    fixture = json.loads(ledger.read_text())
    fixture["state"].update(capacity=n, memoryBudget=4096, streak=3, reason="시뮬레이션")
    ledger.write_text(json.dumps(fixture))

capacity(0)
fixed = json.loads(run("renew", token))
assert fixed["granted"] == lease["granted"] and fixed["suggested"] == 0
assert json.loads(run("renew", token, "--boundary"))["granted"] == 0
capacity(2)
assert json.loads(run("renew", token))["granted"] == 2
run("release", token)
target = "orca_session_id:" + str(uuid.uuid4())
def preview():
    cmd = cli + ["run", "job", "--session", target, "--", "/usr/bin/true"]
    return subprocess.run(cmd, check=True, text=True, capture_output=True, timeout=25).stderr
assert "경고를 생략" in preview()
if "--preview" in sys.argv:
    target=sys.argv[sys.argv.index("--preview")+1]
    assert "미리보기" in preview() and "미리보기" not in preview()
    print("known local chat preview dedup OK")
print("fixed hold, cooperative resizing, unknown target suppressed OK")

# Two clients with distinct leases in the same directory. Only the isolated
# fixture's target changes. No stress generator or message delivery.
cli[-1]=str(work/"competition")
ledger=work/"competition/ledger-v1.json"
run("check")
capacity(2)
tokens=[str(uuid.uuid4()),str(uuid.uuid4())]
owners=[subprocess.Popen(["/bin/sleep","2"]) for _ in tokens]
def request_session(i):
    return json.loads(run("request","--id",tokens[i],"--pid",str(owners[i].pid),
                          "--session","orca_session_id:"+str(uuid.uuid4()),"--max","2"))
assert request_session(0)["granted"]==2
assert request_session(1)["granted"]==0
capacity(0)
assert json.loads(run("renew",tokens[0],"--boundary"))["granted"]==0
capacity(1)
assert json.loads(run("renew",tokens[1]))["granted"]==1
capacity(3)
assert json.loads(run("renew",tokens[0]))["granted"]==2
assert sum(j["granted"] for j in status()["jobs"])==3
for token in tokens:
    run("release",token)
for owner in owners:
    owner.wait(timeout=4)
assert len(json.loads(run("history")))>=5
print("two sessions [2,0] -> [0,0] -> [0,1] -> [2,1] OK")

local=work/"project"
(local/".git").mkdir(parents=True)
run("codex-enable",cwd=local)
config=local/".codex/hooks.json"
assert json.loads(config.read_text())==json.loads(run("codex-hooks"))
run("codex-enable",cwd=local,want=75)
run("codex-disable",cwd=local)
assert not config.exists() and len(list((local/".codex").glob("orm-disabled-*.json")))==1
config.write_text("{}")
run("codex-disable",cwd=local,want=75)
run("codex-enable",cwd=local,want=75)
assert config.read_text()=="{}"
print("project Codex opt-in, archive, existing file protection OK")
cli[-1] = str(work / "tools")

if "--tools" in sys.argv:
    # Offline caches only. No downloaded packages or browser processes.
    for kind, package, version, install, test in [
        ("jest", "jest", "29.7.0", ["yarn", "install", "--offline", "--ignore-scripts"],
         'test("arithmetic",()=>expect(1+1).toBe(2));'),
        ("playwright", "@playwright/test", "1.63.0", ["pnpm", "install", "--offline", "--ignore-scripts"],
         'const {test,expect}=require("@playwright/test");test("arithmetic",()=>expect(1+1).toBe(2));')
    ]:
        project = work / kind
        project.mkdir()
        (project / "package.json").write_text(json.dumps({"private":True,"dependencies":{package:version}}))
        subprocess.run(install, cwd=project, check=True, timeout=40, stdout=subprocess.DEVNULL)
        (project / "tiny.test.js").write_text(test)
        literal = "npx jest" if kind=="jest" else "npx playwright test"
        event = dict(hook_event_name="PreToolUse",tool_name="Bash",tool_input=dict(command=literal))
        assert not run("hook","bash",cwd=project,stdin=json.dumps(event))
        for unsafe in [literal+" && echo x",literal+" --token secret",literal+";exit",literal+"\n"]:
            event["tool_input"]["command"]=unsafe
            assert not run("hook","bash",cwd=project,stdin=json.dumps(event))
        run("run",kind,"--","--workers=8",cwd=project,want=75)
        run("run",kind,"--","tiny.test.js",":::","tiny.test.js",cwd=project)
        decisions=json.loads(run("history"))
        assert sum(d["detail"].startswith(kind+" ") and "시작" in d["detail"] for d in decisions)==2
        print(kind,version,"legacy hook inert and explicit test OK")

    home = work / "home"
    home.mkdir()
    hooks = json.loads(run("claude-settings"))
    for handlers in hooks["hooks"].values():
        for rule in handlers[0]["hooks"]:
            rule["command"] = rule["command"].replace(" hook ", " --state-dir "+shlex.quote(str(work/"claude-state"))+" hook ")
    settings = home / "isolated.json"
    settings.write_text(json.dumps(hooks))
    env = dict(HOME=str(home),CLAUDE_CONFIG_DIR=str(home/".claude"),PATH="/usr/bin:/bin:/usr/sbin",
               CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC="1",TERM="dumb")
    subprocess.run(["sandbox-exec","-p","(version 1) (allow default) (deny network*)",
                    shutil.which("claude"),"--setting-sources","","--settings",str(settings),"--init-only"],
                   cwd=home,env=env,timeout=20,check=True)
    assert not (work/"claude-state/ledger-v1.json").exists()
    print("Claude Code offline SessionStart OK")
