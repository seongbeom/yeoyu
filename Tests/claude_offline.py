"""Exercise a real Claude Code SessionStart hook, with no remote model or tools."""
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
import json
import shlex
import shutil
import subprocess
import tempfile
import threading

root = Path(__file__).resolve().parents[1]
(root / ".integration").mkdir(exist_ok=True)
home = Path(tempfile.mkdtemp(dir=root / ".integration"))
tool = home / "node_modules/.bin/jest"
tool.parent.mkdir(parents=True)
tool.write_text("#!/bin/sh\nexit 17\n")
tool.chmod(0o700)
settings = home / "test.json"
binary = str(root / "dist/Yeoyu/orm")
hooks = json.loads(subprocess.check_output([binary, "claude-settings"]))
state = home / "hook-state"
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
        block = (dict(type="tool_use", id="toolu_fixture", name="Bash", input={})
                 if first else dict(type="text", text=""))
        delta = (dict(type="input_json_delta",partial_json='{"command":"npx jest"}')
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
    env=dict(HOME=str(home),CLAUDE_CONFIG_DIR=str(home/".claude"),PATH="/usr/bin:/bin:/usr/sbin",
             CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC="1",TERM="dumb",
             ANTHROPIC_API_KEY="local-fake",ANTHROPIC_BASE_URL=f"http://127.0.0.1:{port}")
    policy=f'(version 1) (allow default) (deny network*) (allow network-outbound (remote ip "localhost:{port}"))'
    process=subprocess.run(["sandbox-exec","-p",policy,shutil.which("claude"),
        "--setting-sources","","--settings",str(settings),"--no-session-persistence","--verbose",
        "--include-hook-events","--output-format","stream-json","--max-turns","2","-p","fixture"],
        stdin=subprocess.DEVNULL,capture_output=True,cwd=home,env=env,timeout=30)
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
    assert ("SessionStart",0,False,False) in results
    assert not any(row[0] == "PreToolUse" for row in results)
    assert not (state/"ledger-v1.json").exists()
