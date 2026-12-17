"""Exercise native omp with an isolated profile, a local model and loopback-only access."""
import argparse
import fcntl
from http.server import BaseHTTPRequestHandler, HTTPServer
import json
from pathlib import Path
import shutil
import subprocess
import tempfile
import threading
import time

from terminal_profiles import PROFILES, via


class Model(BaseHTTPRequestHandler):
    calls = 0
    denied = False
    returned = False

    def log_message(self, *args):
        pass

    def do_POST(self):
        if not self.path.endswith("/chat/completions"):
            self.send_error(404)
            return
        size = int(self.headers.get("Content-Length", 0))
        if not 0 < size < 4 * 1024 * 1024:
            self.send_error(413)
            return
        body = json.loads(self.rfile.read(size))
        cls = type(self)
        # omp first probes model capabilities with unrelated requests.
        has_bash = any(t.get("function", {}).get("name") == "bash" for t in body.get("tools", []))
        if has_bash:
            cls.calls += 1
        first = has_bash and cls.calls == 1
        if first:
            sample()
            delta = dict(role="assistant", tool_calls=[
                dict(index=0, id="call_fixture", type="function", function=dict(
                    name="bash", arguments=json.dumps(dict(command=command))))])
        else:
            replies = [str(m.get("content")) for m in body.get("messages", []) if m.get("role") == "tool"]
            cls.denied |= any("YEOYU" in reply and "Retry after" in reply for reply in replies)
            cls.returned |= any(Path(line).resolve() == project for reply in replies
                                for line in reply.splitlines() if line.startswith("/"))
            delta = dict(role="assistant", content="done")
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.end_headers()
        for change, stop in [(delta, None), ({}, "tool_calls" if first else "stop")]:
            chunk = dict(id="fixture", object="chat.completion.chunk", model="local-test",
                         created=int(time.time()), choices=[dict(index=0, delta=change, finish_reason=stop)])
            self.wfile.write(("data: " + json.dumps(chunk) + "\n\n").encode())
        self.wfile.write(b"data: [DONE]\n\n")


args = argparse.ArgumentParser(description=__doc__)
args.add_argument("--omp", type=Path, default=shutil.which("omp"))
args.add_argument("--cli", type=Path, default=Path(__file__).resolve().parents[1] / "dist/Yeoyu/yeoyu")
args.add_argument("--case", choices=["hold", "ready", "light"], default="hold")
args.add_argument("--via", choices=PROFILES)
opts = args.parse_args()
if not opts.omp:
    args.error("Specify the native omp executable with --omp")
binary = opts.cli.resolve(strict=True)
host = Path(opts.omp).resolve(strict=True)
command = "pwd" if opts.case == "light" else "npm test"
with tempfile.TemporaryDirectory() as tmp, HTTPServer(("127.0.0.1", 0), Model) as server:
    home = Path(tmp).resolve()
    project = home / "project"
    project.mkdir()
    marker = home / "proof"
    fake = home / "npm"
    fake.write_text('#!/bin/sh\n[ "$1" = test ] && /usr/bin/touch "$HOME/proof"\n')
    fake.chmod(0o700)
    env = dict(HOME=str(home), PATH=str(home)+":/usr/bin:/bin", TMPDIR=str(home),
               SHELL="/bin/bash", TERM="dumb", NO_COLOR="1")
    port = server.server_port
    sandbox = ["sandbox-exec", "-p", f"""(version 1)(allow default)(deny network*)
        (deny mach-lookup (global-name "com.apple.securityd"))
        (allow network-outbound (remote ip "localhost:{port}"))"""]

    def run(*cmd):
        return subprocess.check_output([binary, *cmd], env=env, cwd=home, timeout=8)

    run("connect", "enable", "omp", "--confirm")
    config = home / ".omp/agent"
    (config / "models.yml").write_text(f"""providers:
  fixture:
    baseUrl: http://127.0.0.1:{port}/v1
    api: openai-completions
    apiKey: dummy-local-only
    models:
      - id: local-test
        name: Local Test
        contextWindow: 128000
        maxTokens: 1024
""")
    run("check")
    state = home / "Library/Application Support/Yeoyu"
    ledger = state / "ledger-v1.json"

    def sample():
        run("check")
        obj = json.loads(ledger.read_bytes())
        s = obj["state"]
        s["samples"][-1].update(pressure=1 if opts.case == "ready" else 4,
                                cpu=25, heat=0, spare=9, disk=50, delta=0)
        s.update(memoryRecovery=0, critical=0, streak=0, calm=4, capacity=3, memoryBudget=4096)
        ledger.write_text(json.dumps(obj))

    with (state / "dashboard.lock").open("w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        cmd = [host, "--offline", "--no-lsp", "--no-skills", "--no-session",
               "--no-title", "--no-context-files", "--model", "fixture/local-test",
               "--tools", "bash", "--mode", "json", "-p", "fixture"]
        result = subprocess.run([*sandbox, *via(opts.via, cmd, env)], cwd=project,
                                env=env, capture_output=True, timeout=35,
                                stdin=subprocess.DEVNULL)
        server.shutdown()
    record = json.loads(ledger.read_bytes())["state"].get("guardResults", {}).get("omp")
    print("omp", opts.case, "exit", result.returncode, "calls", Model.calls, "reply", record,
          "blocked", Model.denied, "pwd", Model.returned, "ran", marker.exists())
    assert result.returncode == 0 and Model.calls >= 2
    assert command.encode() not in ledger.read_bytes()
    if opts.case == "light":
        assert Model.returned and not record and not marker.exists()
    else:
        assert record == dict(allows=int(opts.case == "ready"), holds=int(opts.case == "hold"))
        assert Model.denied == (opts.case == "hold") and marker.exists() == (opts.case == "ready")
    run("connect", "disable", "omp", "--confirm")
    assert not (config / "extensions/yeoyu-guard.ts").exists()
