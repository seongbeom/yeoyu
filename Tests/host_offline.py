"""Exercise real macOS CLIs, isolated from accounts, with synthetic tool events.

Usage: python3 Tests/host_offline.py agy|codex [--ready]
       python3 Tests/host_offline.py agy|codex --user-guard [--review] [--debug-cli]
       python3 Tests/host_offline.py codex --user-guard --review --profiles
       python3 Tests/host_offline.py agy --user-guard --ready --interactive
       python3 Tests/host_offline.py codex --shell-cycle [--builds-only [--light]]
The shell cycle uses Codex's native read-only sandbox, a loopback model,
a temporary home and a fixed pwd or inert npm fixture. It does not install hooks.
The default Codex hook fixture requires interactive review of the temporary project's hooks.
For user hooks, --review opens the normal Codex review UI in the disposable HOME.
Without it the Codex fixture checks that untrusted hooks are skipped.
Only use with a local build you trust. The host receives no user credentials.
"""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import fcntl
import json
from pathlib import Path
import shutil
import shlex
import subprocess
import sys
import tempfile
import threading
import time

from terminal_profiles import PROFILES, via


class Fixture(BaseHTTPRequestHandler):
    calls = 0
    sent = False
    denied = False
    recovery = None
    completed = False
    read_only_wait = False
    waiting = False
    starts_before = 0
    delayed_before = 0

    def log_message(self, *args):
        pass

    def do_POST(self):
        if not (self.path.endswith("/responses") or "generatecontent" in self.path.lower()):
            self.send_error(404)
            return
        size = int(self.headers.get("Content-Length", 0))
        if not 0 <= size <= 4 * 1024 * 1024:
            self.send_error(413)
            return
        data = self.rfile.read(size)
        if (cycle or (tool == "codex" and user_guard and ready)) and Fixture.sent:
            for item in json.loads(data).get("input", []):
                if isinstance(item, dict) and item.get("type") == "function_call_output":
                    answer = str(item.get("output", ""))
                    Fixture.completed |= ("fixture-ran" if user_guard else str(project)) in answer
                    Fixture.read_only_wait |= ("읽기 전용 셸 · 자원 회복 대기" in answer
                                               and "읽기 전용 셸 · 대기 해제" in answer)
        Fixture.calls += 1
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.end_headers()
        if tool == "codex":
            self.codex()
        else:
            self.gemini(json.loads(data))

    def send(self, event, **kw):
        data = json.dumps(dict(type=event, **kw))
        self.wfile.write(("event: " + event + "\ndata: " + data + "\n\n").encode())

    def codex(self):
        self.send("response.created", response=dict(id="resp_test"))
        if not Fixture.sent:
            sample()
            item = dict(type="function_call", id="fc_test", name="exec_command",
                        call_id="call_test", arguments=json.dumps(dict(cmd=command)))
        else:
            item = dict(type="message", role="assistant", id="msg_test",
                        content=[dict(type="output_text", text="done")])
        self.send("response.output_item.done", item=item, output_index=0)
        self.send("response.completed", response=dict(id="resp_test", status="completed", output=[item]))

    def gemini(self, obj):
        tools = {f.get("name") for t in obj.get("tools", []) for f in t.get("functionDeclarations", [])}
        if "run_command" in tools and not Fixture.sent:
            sample()
            part = dict(functionCall=dict(name="run_command", args=dict(
                CommandLine=command, toolSummary="test", IsDaemon=False, WaitMsBeforeAsync=500)))
        else:
            last = str(obj.get("contents", [])[-1:])
            if interactive and "functionResponse" in last:
                Fixture.completed |= "fixture-ran" in last
            Fixture.denied |= "denied" in last and "YEOYU" in last
            part = dict(text="done")
        msg = dict(candidates=[dict(index=0, content=dict(parts=[part], role="model"),
                                    finishReason="STOP")], usageMetadata=dict(totalTokenCount=5))
        self.wfile.write(("data: " + json.dumps(msg) + "\n\n").encode())


def pressure(high):
    # Synchronize with the real host heartbeat. Never replace a newer lease.
    tick = home / ("high" if high else "recovered")
    subprocess.check_output([binary, "--state-dir", tick, "check"], cwd=project, env=env)
    now = json.loads((tick / ledger.name).read_bytes())["state"]["samples"][-1]["time"]
    with (private / "lock").open() as handle:
        fcntl.flock(handle, fcntl.LOCK_EX)
        obj = json.loads(ledger.read_bytes())
        state = obj["state"]
        if high:
            Fixture.starts_before = state.get("shellStarted", 0)
            Fixture.delayed_before = state.get("shellDelayed", 0)
        state["samples"][-1].update(time=now, pressure=4 if high else 1, spare=8, cpu=20, heat=0, disk=30)
        state.update(memoryRecovery=0, critical=0, streak=0, calm=4, capacity=2, memoryBudget=4096)
        tmp = ledger.with_suffix(".tmp")
        tmp.write_text(json.dumps(obj))
        tmp.replace(ledger)


def recover():
    try:
        # Other startup shells can run concurrently. Only the model's
        # function_call_output proves what happened to the test command.
        time.sleep(1.2)
        Fixture.waiting = not Fixture.completed and Fixture.calls == 1
    finally:
        pressure(False)


def sample():
    if cycle:
        pressure(True)
        Fixture.sent = True
        Fixture.recovery = threading.Thread(target=recover)
        Fixture.recovery.start()
        return
    subprocess.check_output([binary, "check"], cwd=project, env=env)
    obj = json.loads(ledger.read_text())
    state = obj["state"]
    state["samples"][-1].update(pressure=1 if ready else 4, cpu=20, spare=8, heat=0, disk=30)
    state.update(memoryRecovery=0, critical=0, streak=0, calm=4, capacity=2, memoryBudget=4096)
    ledger.write_text(json.dumps(obj))
    Fixture.sent = True


def review():
    # Use the host's own review UI, never a global settings file or a trust bypass.
    print("Review both YEOYU hooks in the disposable test profile, then exit with /quit.")
    subprocess.run([*sandbox, host, "--no-daemon", "--no-alt-screen", "--sandbox", "workspace-write"],
                   cwd=project, env=env, check=True)


if len(sys.argv) < 2 or sys.argv[1] not in ("codex", "agy"):
    raise SystemExit(__doc__)
tool = sys.argv[1]
ready = "--ready" in sys.argv
cycle = "--shell-cycle" in sys.argv
selective = "--builds-only" in sys.argv
light = "--light" in sys.argv
user_guard = "--user-guard" in sys.argv
assert not (cycle and user_guard)
if user_guard and tool == "codex" and ready and "--review" not in sys.argv:
    raise SystemExit("The ready test requires Codex review of the temporary hooks.")
if (selective and not cycle) or (light and not selective):
    raise SystemExit(__doc__)
if cycle and (tool != "codex" or ready):
    raise SystemExit(__doc__)
cli = ".build/debug/orm" if "--debug-cli" in sys.argv else "dist/Yeoyu/orm"
binary = (Path(__file__).resolve().parents[1] / cli).resolve(strict=True)
host = shutil.which(tool)
if not host:
    raise SystemExit(f"{tool} is not installed")
command = "/bin/pwd" if cycle else "/usr/bin/touch proof"
with tempfile.TemporaryDirectory() as temp, ThreadingHTTPServer(("127.0.0.1", 0), Fixture) as server:
    home = Path(temp).resolve()
    project = home / "project"
    project.mkdir()
    interactive = "--interactive" in sys.argv
    if interactive:
        assert tool == "agy" and ready and user_guard
    matrix = "--profiles" in sys.argv
    if matrix:
        assert user_guard and not ready and (tool != "codex" or "--review" in sys.argv)
    if user_guard:
        command = "npm test"
        fake = home / "npm"
        fake.write_text('#!/bin/sh\n[ "$1" = test ] || exit 2\n/usr/bin/touch '
                        + shlex.quote(str(project / "proof")) + ' && echo fixture-ran\n')
        fake.chmod(0o700)
        if interactive or (tool == "codex" and ready):
            command = str(fake) + " test"
    if selective and not light:
        command = "npm test"
        fake = home / "npm"
        fake.write_text('#!/bin/sh\n[ "$1" = test ] && /bin/pwd\n')
        fake.chmod(0o700)
    (project / ".git").mkdir()
    port = server.server_port
    base = f"http://127.0.0.1:{port}"
    threading.Thread(target=server.serve_forever, daemon=True).start()
    env = dict(HOME=str(home), SHELL="/bin/zsh", TERM="xterm-256color", PATH="/usr/bin:/bin:/usr/sbin")
    policy = "(version 1) (allow default) (deny network*)"
    if tool == "codex":
        config = home / ".codex"
        config.mkdir()
        (config / "config.toml").write_text(f'''model_provider = "fixture"
model = "gpt-5.4"
[model_providers.fixture]
name = "fixture"
base_url = "{base}/v1"
wire_api = "responses"
stream_max_retries = 0
request_max_retries = 0
[projects."{project}"]
trust_level = "trusted"
[analytics]
enabled = false
''')
        if shutil.which("node"):
            env["PATH"] = str(Path(shutil.which("node")).parent) + ":" + env["PATH"]
        env["CODEX_HOME"] = str(config)
        policy += f' (allow network-outbound (remote ip "localhost:{port}"))'
        options = ["exec", "--ephemeral", "--skip-git-repo-check", "--sandbox", "workspace-write", "fixture"]
    else:
        config = home / ".gemini/antigravity-cli"
        config.mkdir(parents=True)
        (config / "settings.json").write_text(json.dumps(dict(modelProvider="gemini")))
        env.update(GEMINI_API_KEY="fixture-only", GOOGLE_GEMINI_BASE_URL=base)
        # agy starts its own loopback service on an ephemeral port.
        policy += (' (allow network-bind network-inbound (local ip "localhost:*"))'
                   ' (allow network-outbound (remote ip "localhost:*"))'
                   ' (deny mach-lookup (global-name "com.apple.securityd"))')
        options = ["--print-timeout", "15s", "--output-format", "json", "-p", "fixture"]
    if interactive:
        options = ["-i", "fixture"]
    sandbox = ["/usr/bin/sandbox-exec", "-p", policy]
    if user_guard:
        env["PATH"] = str(home) + ":" + env["PATH"]
        subprocess.check_output([binary, "connect", "enable", tool, "--confirm"], cwd=home, env=env)
    if cycle or (tool == "codex" and user_guard and ready):
        # Two nested seatbelt profiles fail on macOS. Let the CLI install its
        # own profile. Only the loopback fixture is configured as a model provider.
        blocked = "http://127.0.0.1:1"
        env.update({key: blocked for key in ("HTTP_PROXY", "HTTPS_PROXY", "ALL_PROXY",
                                             "http_proxy", "https_proxy", "all_proxy")})
        if selective:
            env["PATH"] = str(home) + ":" + env["PATH"]
        env.update(TMPDIR=str(home), NO_PROXY="localhost,127.0.0.1",
                   no_proxy="localhost,127.0.0.1", CODEX_DISABLE_UPDATE_CHECK="1")
        if cycle:
            options = ["exec", "--ephemeral", "--skip-git-repo-check", "--sandbox", "read-only", "fixture"]
    elif not user_guard:
        subprocess.check_output([binary, tool + "-shell-enable"], cwd=project, env=env)
    private = home / "Library/Application Support/Yeoyu"
    private.mkdir(parents=True, mode=0o700)
    ledger = private / "ledger-v1.json"
    with (private / "dashboard.lock").open("w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        if tool == "codex" and not cycle and (not user_guard or "--review" in sys.argv):
            review()
        prefix = [binary, "supervise", *(["--builds-only"] if selective else []), "--"] if cycle else sandbox
        if tool == "codex" and user_guard and ready:
            # Use the normal Codex workspace sandbox for the inert fixture.
            # A second outer sandbox-exec prevents sandbox setup on macOS.
            prefix = []
        for n, profile in enumerate(PROFILES if matrix else [None], start=1):
            child_env = env.copy()
            if matrix:
                project = home / ("other-folder-" + profile)
                project.mkdir()
                Fixture.calls = 0
                Fixture.denied = Fixture.sent = False
            command_line = via(profile, [host, *options], child_env)
            if interactive:
                print("Approve only the local temporary npm fixture once, then exit Antigravity.")
                proc = subprocess.run([*prefix, *command_line], cwd=project, env=child_env, timeout=120)
            else:
                proc = subprocess.run([*prefix, *command_line], stdin=subprocess.DEVNULL,
                                      cwd=project, env=child_env, timeout=30, capture_output=True)
            if matrix:
                counts = json.loads(ledger.read_bytes())["state"].get("guardResults", {}).get(tool)
                print(tool, profile, "exit", proc.returncode, "calls", Fixture.calls,
                      "cumulative guard", counts, flush=True)
                assert Fixture.calls >= 2 and proc.returncode == 0
                assert counts == dict(allows=0, holds=n)
                assert not (home / "project/proof").exists()
                assert Fixture.denied or b"YEOYU" in proc.stderr
        if Fixture.recovery:
            Fixture.recovery.join(6)
        server.shutdown()
    if cycle:
        state = json.loads(ledger.read_bytes())["state"]
        starts = state.get("shellStarted", 0) - Fixture.starts_before
        delayed = state.get("shellDelayed", 0) - Fixture.delayed_before
        print("Codex native sandbox: startup checks", Fixture.starts_before, "new starts", starts,
              "delayed", delayed, "held", Fixture.waiting, "completed", Fixture.completed)
        if light:
            assert proc.returncode == 0 and Fixture.completed and not Fixture.read_only_wait
            assert not Fixture.waiting and not state["jobs"] and not starts and not delayed
            print("Codex lightweight query completed during simulated pressure")
            raise SystemExit(0)
        assert proc.returncode == 0 and Fixture.sent and Fixture.waiting and Fixture.completed
        assert not state["jobs"]
        assert Fixture.read_only_wait, "missing read-only wait or resume"
        print("Codex read-only command waited for recovery and returned its working directory")
        assert command.encode() not in ledger.read_bytes()
        raise SystemExit(0)
    if not user_guard:
        subprocess.check_output([binary, tool + "-shell-disable"], cwd=project, env=env)
    print(tool, "exit", proc.returncode, "calls", Fixture.calls)
    assert proc.returncode == 0 and Fixture.sent
    # In headless mode agy may independently require an interactive permission
    # even after an allow. Verify this separately without relaxing host policy.
    if Fixture.calls < 2:
        assert not interactive and ready and tool == "agy" and Fixture.calls == 1
        assert any(a.get("action") == "command" for a in json.loads(proc.stdout)["denied_actions"])
        print("agy headless permission still required")
    if tool == "codex" and user_guard and "--review" not in sys.argv:
        assert not json.loads(ledger.read_text())["state"].get("guardResults")
        print("No response before Codex hook review. Use --review to verify the approved path.")
        raise SystemExit(0)
    result = json.loads(ledger.read_text())["state"]["guardResults"][tool]
    assert result == dict(allows=int(ready), holds=len(PROFILES) if matrix else int(not ready))
    ran = (project / "proof").exists()
    if tool == "codex" and user_guard and ready:
        assert ran and Fixture.completed, "expected workspace fixture output"
    if interactive:
        assert ran and Fixture.completed
    if not ready:
        assert not ran and (Fixture.denied or b"YEOYU" in proc.stderr)
    assert b"proof" not in ledger.read_bytes()
    if user_guard:
        subprocess.check_output([binary, "connect", "disable", tool, "--confirm"], cwd=home, env=env)
    print(tool, "hook", result, "marker", ran, "host permission checks still apply")
