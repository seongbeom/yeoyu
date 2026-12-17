"""Exercise Claude Code SessionStart or filtered PreToolUse with a loopback model."""
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
import json
import shlex
import fcntl
import sys
import shutil
import subprocess
import tempfile
import threading
import time

from terminal_profiles import via

root = Path(__file__).resolve().parents[1]
(root / ".integration").mkdir(exist_ok=True)
profile = tempfile.TemporaryDirectory(dir=root / ".integration")
home = Path(profile.name)
tool = home / "node_modules/.bin/jest"
tool.parent.mkdir(parents=True)
tool.write_text("#!/bin/sh\nexit 17\n")
tool.chmod(0o700)
settings = home / "test.json"
binary = str(root / "dist/Yeoyu/orm")
if "--debug-cli" in sys.argv:
    binary = str(root / ".build/debug/orm")
shells = "--shells" in sys.argv
selective = "--builds-only" in sys.argv
assert not selective or shells
paired = "--paired" in sys.argv
plugin = "--plugin" in sys.argv or paired
disconnect = "--disconnect" in sys.argv
hot = "--hot" in sys.argv or disconnect
project = "--project" in sys.argv or hot
assert not (plugin and project)
user_guard = "--user-guard" in sys.argv
assert not user_guard or not (plugin or project or shells)
guard = user_guard or "--protect" in sys.argv or plugin or project
cwd = home / "work" if project else home
extra = []
if user_guard:
    subprocess.check_output([binary, "connect", "enable", "claude", "--confirm"],
                            cwd=home, env={"HOME":str(home),"PATH":"/usr/bin:/bin"})
    cwd = home / "unrelated-project"
    cwd.mkdir()
if project:
    (cwd / ".git").mkdir(parents=True)
    def connect(enable=True):
        subprocess.check_output([binary, "claude-protect-enable" if enable else "claude-protect-disable"], cwd=cwd,
            env={"HOME":str(home),"PATH":"/usr/bin:/bin","CLAUDE_CONFIG_DIR":str(home/".claude")})
    if not hot or disconnect:
        connect()
light = "--light" in sys.argv
reserved = "--reserved" in sys.argv
assert not reserved or user_guard
ready = "--ready" in sys.argv or reserved
assert not ready or (guard and not light)
assert not disconnect or (not light and not ready)
# Only this temporary, inert executable may act as npm in the exercise.
marker = home / "ran-fixture"
npm = home / "npm"
npm.write_text('#!/bin/sh\n[ "$1" = test ] && touch "$HOME/ran-fixture"\n')
npm.chmod(0o700)
if shells or paired:
    assert not (shells and guard)
    state = home / "Library/Application Support/Yeoyu"
    ledger = state / "ledger-v1.json"
    hooks = {}
    held = threading.Event()

    def shell_budget(allow):
        # Preserve the real host lease. Only the temporary HOME is modified.
        tick = home / ("release" if allow else "wait")
        subprocess.check_output([binary, "--state-dir", tick, "check"],
                                env={"HOME": str(home), "PATH": "/usr/bin:/bin"})
        now = json.loads((tick / ledger.name).read_text())["state"]["samples"][-1]["time"]
        with (state / "lock").open() as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            obj = json.loads(ledger.read_text())
            obj["state"]["samples"][-1].update(
                time=now, pressure=1 if allow else 4, cpu=30, heat=0, spare=6, disk=20)
            obj["state"].update(streak=0, critical=0, capacity=1, calm=3,
                                memoryRecovery=0, memoryBudget=2048)
            replacement = state / "next"
            replacement.write_text(json.dumps(obj))
            replacement.replace(ledger)

    def release_when_waiting():
        try:
            for _ in range(90):
                jobs = json.loads(ledger.read_text())["state"]["jobs"]
                if any(j.get("shellTask") and "started" not in j for j in jobs):
                    time.sleep(.35)
                    if not marker.exists():
                        held.set()
                    return
                time.sleep(.02)
        finally:
            shell_budget(True)
if guard:
    state = home / "Library/Application Support/Yeoyu"
    stub = home / "claude"
    stub.write_text('#!/bin/sh\n[ "$1" = --settings ] && printf "%s" "$2"\n')
    stub.chmod(0o700)
    hooks = json.loads(subprocess.check_output([binary, "agent", "claude", "--protect",
        "--executable", str(stub)], env={"HOME":str(home),"PATH":"/usr/bin:/bin"}, cwd=home))
    assert set(hooks["hooks"]) == {"PreToolUse"}
    if plugin:
        stub.write_text('#!/bin/sh\n[ "$1" = --plugin-dir ] && printf "%s" "$2"\n')
        folder = subprocess.check_output([binary, "agent", "claude", "--plugin",
            "--executable", str(stub)], env={"HOME":str(home),"PATH":"/usr/bin:/bin"}, cwd=home, text=True)
        assert (Path(folder) / "hooks/hooks.json").is_file()
        extra = ["--plugin-dir", folder]
    if plugin or project or user_guard:
        hooks = {}
    lock = (state / "dashboard.lock").open("w")
    fcntl.flock(lock, fcntl.LOCK_EX)
    ledger = state / "ledger-v1.json"
    # A synthetic pressure signal, refreshed when the model asks for a tool.
    def signal():
        if paired:
            return shell_budget(ready)
        ledger.unlink()
        subprocess.check_output([binary, "check"], env={"HOME":str(home),"PATH":"/usr/bin:/bin"})
        obj = json.loads(ledger.read_text())
        obj["state"]["samples"][-1].update(
            pressure=1 if ready else 4, cpu=30, heat=0, spare=6, disk=20)
        obj["state"].update(streak=0, critical=0, capacity=1, calm=3, memoryBudget=2048,
                            memoryRecovery=0)
        if reserved:
            obj["state"]["guardStarts"] = [obj["state"]["samples"][-1]["time"] - 2]
            obj["state"]["samples"][-1].update(pressure=2, spare=7.6)
        ledger.write_text(json.dumps(obj))
elif not shells:
    state = home / "hook-state"
    hooks = json.loads(subprocess.check_output([binary, "claude-settings"]))
    assert set(hooks["hooks"]) == {"SessionStart"}
    for event in ["SessionStart"]:
        for handler in hooks["hooks"][event][0]["hooks"]:
            handler["command"] = handler["command"].replace(" hook ", " --state-dir " + shlex.quote(str(state)) + " hook ")
settings.write_text(json.dumps(hooks))

class Synthetic(BaseHTTPRequestHandler):
    calls = 0

    def log_message(self,*args):
        pass

    def do_POST(self):
        # Ignore all request contents. Only the canned reply is relevant.
        if not self.path.startswith("/v1/messages"):
            self.send_error(404)
            return
        Synthetic.calls += 1
        first = Synthetic.calls == 1
        if first and shells:
            shell_budget(False)
            if not (selective and light):
                threading.Thread(target=release_when_waiting, daemon=True).start()
        if first and guard:
            if hot:
                connect(not disconnect)
                time.sleep(2)
            signal()
            if reserved:
                Synthetic.reservation_time = time.time()
        command = ("pwd" if light else "npm test") if guard or shells else "npx jest"
        block = (dict(type="tool_use", id="toolu_fixture", name="Bash", input={})
                 if first else dict(type="text", text=""))
        delta = (dict(type="input_json_delta",partial_json=json.dumps({"command":command}))
                 if first else dict(type="text_delta",text="done"))
        events = [
            dict(type="message_start", message=dict(type="message", id="msg_fixture", role="assistant",
                model="claude-sonnet-4-5", content=[],stop_reason=None,usage=dict(input_tokens=1,output_tokens=0))),
            dict(type="content_block_start",index=0,content_block=block),
            dict(type="content_block_delta",index=0,delta=delta),
            dict(type="content_block_stop",index=0),
            dict(type="message_delta",delta=dict(stop_reason="tool_use" if first else "end_turn",stop_sequence=None),
                 usage=dict(output_tokens=1)),
            dict(type="message_stop")
        ]
        self.send_response(200)
        self.send_header("Content-Type","text/event-stream")
        self.end_headers()
        for event in events:
            self.wfile.write(("event: "+event["type"]+"\ndata: "+json.dumps(event)+"\n\n").encode())

with HTTPServer(("127.0.0.1",0),Synthetic) as server:
    port=server.server_port
    threading.Thread(target=server.serve_forever,daemon=True).start()
    env=dict(HOME=str(home),CLAUDE_CONFIG_DIR=str(home/".claude"),PATH=str(home)+":/usr/bin:/bin:/usr/sbin",
             CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC="1",TERM="dumb",
             ANTHROPIC_API_KEY="local-fake",ANTHROPIC_BASE_URL=f"http://127.0.0.1:{port}")
    policy=f'(version 1) (allow default) (deny network*) (allow network-outbound (remote ip "localhost:{port}"))'
    if shells or paired:
        env["SHELL"] = "/bin/bash"
    prefix = [binary, "supervise", "--"] if shells or paired else []
    if selective:
        # The shim adds test-only host flags. YEOYU generates its own
        # session-scoped settings exactly as for a GUI launch.
        stub = home / "claude"
        stub.write_text("#!/bin/sh\nexec " + shlex.quote(shutil.which("claude"))
            + ' "$@" --allowedTools "Bash(npm test)" "Bash(pwd)" --setting-sources ""'
            + ' --no-session-persistence --verbose --include-hook-events --output-format stream-json'
            + ' --max-turns 2 -p fixture\n')
        stub.chmod(0o700)
        invocation = [binary, "agent", "claude", "--guard-builds", "--executable", str(stub)]
    else:
        invocation = [*prefix, shutil.which("claude"),
        *(["--allowedTools", "Bash(npm test)", "Bash(pwd)"] if guard or shells else []),
        *extra, "--setting-sources","local" if project else "user" if user_guard else "","--settings",str(settings),"--no-session-persistence","--verbose",
        "--include-hook-events","--output-format","stream-json","--max-turns","2","-p","fixture"]
    if "--via" in sys.argv:
        assert user_guard
        invocation = via(sys.argv[sys.argv.index("--via") + 1], invocation, env)
    process=subprocess.run(["sandbox-exec","-p",policy,*invocation],
        stdin=subprocess.DEVNULL,capture_output=True,cwd=cwd,env=env,timeout=30)
    server.shutdown()
    results=[]
    for line in process.stdout.splitlines():
        try:
            event=json.loads(line)
        except ValueError:
            continue
        if event.get("subtype")=="hook_response":
            results.append((event.get("hook_event"),event.get("exit_code"),
                           '"ask"' in str(event.get("stdout")), "run jest --" in str(event.get("stdout"))))
    print("fixture calls",Synthetic.calls,"exit",process.returncode,"hook events",results)
    if shells:
        count = json.loads(ledger.read_text())["state"].get("shellStarted", 0)
        print("Claude guarded shell starts", count, "npm fixture", marker.exists())
        assert process.returncode == 0 and Synthetic.calls >= 2
        if selective and light:
            # One host-side filter still runs. No YEOYU admission or wait for pwd.
            assert results == [("PreToolUse", 0, False, False)]
            assert count == 0 and not marker.exists() and not held.is_set()
            assert not json.loads(ledger.read_text())["state"].get("shellDelayed")
            assert str(cwd.resolve()).encode() in process.stdout
            print("Claude lightweight query returned under pressure without requesting admission")
        else:
            assert marker.exists() and count == 1
            assert held.is_set() and json.loads(ledger.read_text())["state"]["shellDelayed"] >= 1
            print("Pressure held the shell before execution, recovery released it")
        assert b"npm test" not in ledger.read_bytes()
    elif guard:
        print("plugin",plugin,"project",project,"hot",hot,"ran",marker.exists())
        if paired:
            s = json.loads(ledger.read_text())["state"]
            print("Paired counters", {k:s.get(k) for k in ("shellStarted","shellDelayed","guardAllows","guardHolds")})
            assert not s.get("jobs") and not s.get("guardStarts")
            assert s.get("shellStarted", 0) == int(ready)
            assert not s.get("shellDelayed")
        assert Synthetic.calls >= 2 and process.returncode == 0
        if disconnect:
            assert marker.exists() and not (cwd / ".claude/settings.local.json").exists()
            assert not json.loads(ledger.read_text())["state"].get("guardResults")
            print("Project hook removed during session, command ran without a guard")
            lock.close()
            sys.exit(0)
        assert json.loads(ledger.read_text())["state"].get("guardHolds",0) == (0 if light or ready else 1)
        assert b"npm test" not in ledger.read_bytes()
        if not light:
            counters = json.loads(ledger.read_text())["state"]["guardResults"]["claude"]
            assert counters == {"allows": int(ready), "holds": int(not ready)}
        assert marker.exists() == ready, "Expected execution only with the ready fixture"
        if ready:
            assert json.loads(ledger.read_text())["state"]["guardAllows"] == 1
            if reserved:
                delay = marker.stat().st_mtime - Synthetic.reservation_time
                assert 1.9 <= delay <= 12, delay
                print("Claude marker after reservation", round(delay, 2), "seconds")
        elif not light:
            assert b"YEOYU" in process.stdout
        if user_guard:
            subprocess.check_output([binary, "connect", "disable", "claude", "--confirm"], env=env)
            assert not (home / ".claude/settings.json").exists()
            if light:
                assert str(cwd.resolve()).encode() in process.stdout
        print("Claude synthetic npm marker:", marker.exists(), "light:", light)
        lock.close()
    else:
        assert ("SessionStart",0,False,False) in results
        assert not any(row[0] == "PreToolUse" for row in results)
        assert not (state/"ledger-v1.json").exists()
