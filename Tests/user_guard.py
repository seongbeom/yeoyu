"""No AI account, commands or real config. Test installed user hooks from unrelated folders."""
import fcntl
from hashlib import sha256
import json
import plistlib
from pathlib import Path
from concurrent.futures import ThreadPoolExecutor
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory

root = Path(__file__).resolve().parents[1]
version = plistlib.loads((root / "Info.plist").read_bytes())["CFBundleShortVersionString"]

with TemporaryDirectory() as tmp:
    home = Path(tmp).resolve()
    env = dict(HOME=str(home), PATH="/usr/bin:/bin")
    app = home / "App's Folder" / "yeoyu"
    if "--debug" in sys.argv:
        app.parent.mkdir()
        shutil.copy2(root / ".build/debug/orm", app)
    else:
        archive = root / f"dist/YEOYU-{version}.zip"
        subprocess.run(["/usr/bin/ditto", "-x", "-k", archive, home], check=True)
        (home / "Yeoyu").rename(app.parent)
    paths = {"codex": ".codex/hooks.json", "claude": ".claude/settings.json",
             "agy": ".gemini/config/hooks.json", "omp": ".omp/agent/extensions/yeoyu-guard.ts"}
    secret = "NEVER_EXPOSE_FIXTURE_PRIVATE"
    work = home / "another-project"
    work.mkdir()
    def run(*args, ok=True):
        p = subprocess.run([app, *args], cwd=work, env=env, capture_output=True, timeout=5)
        assert (p.returncode == 0) == ok, (args, p.stderr)
        assert secret.encode() not in p.stdout + p.stderr
        return p.stdout
    def change(tool, mode="enable", ok=True):
        return run("connect", mode, tool, "--confirm", ok=ok).strip()
    assert set(json.loads(run("connect", "status")).values()) == {"off"}
    run("connect", "enable", "claude", ok=False)
    assert not (home / ".claude").exists()
    original = {}
    for tool, path in paths.items():
        dest = home / path
        if tool != "omp":
            dest.parent.mkdir(parents=True, mode=0o700)
            doc = dict(note=secret, nested={"hooks":{}}, other="\\\"}")
            if tool == "claude":
                doc["hooks"] = dict(PreToolUse=[dict(matcher="Edit", hooks=[])], Stop=[])
            if tool == "codex":
                doc["hooks"] = dict(PreToolUse=[])
            original[tool] = (json.dumps(doc, indent=3) + "\n").encode()
            dest.write_bytes(original[tool])
            dest.chmod(0o640)
        assert change(tool) == b"installed"
        change(tool, ok=False)
        if tool != "omp":
            result = json.loads(dest.read_text())
            assert result["note"] == secret and result["nested"] == {"hooks":{}}
            if tool == "claude":
                assert result["hooks"]["PreToolUse"][2]["matcher"] == "Edit"
                assert result["hooks"]["Stop"] == []
        receipt = dest.parent / (".yeoyu-" + tool + "-v1.json")
        assert secret not in receipt.read_text() and str(home) not in receipt.read_text()
        before = dest.read_bytes()
        meta = json.loads(receipt.read_bytes())
        assert meta.pop("version") == 3
        receipt.write_text(json.dumps(meta))
        assert json.loads(run("connect","status"))[tool] == "outdated"
        run("connect", "repair", tool, ok=False)
        assert change(tool, "repair") == b"installed"
        assert dest.read_bytes() == before
        change(tool, "repair", ok=False)
    assert set(json.loads(run("connect","status")).values()) == {"installed"}
    run("check")
    state = home / "Library/Application Support/Yeoyu"
    ledger = state / "ledger-v1.json"
    def signal(pressure, capacity=3, disk=60, cpu=15, streak=0):
        ledger.unlink()
        run("check")
        data = json.loads(ledger.read_bytes())
        data["state"]["samples"][-1].update(pressure=pressure,cpu=cpu,spare=8,heat=0,disk=disk)
        data["state"].update(memoryRecovery=0,critical=0,streak=streak,calm=4,capacity=capacity,memoryBudget=4096)
        ledger.write_text(json.dumps(data))
    def call(tool, command, agent=False):
        if tool == "omp":
            # Run the exact extension as ESM, with a local event emitter.
            node = shutil.which("node")
            if not node:
                return None
            script = (home / paths[tool]).read_text() + """
let cb
yeoyu({on:(event,f) => {cb=f}})
const reply = cb(JSON.parse(await new Promise(resolve => {
  let text=''; process.stdin.on('data', c => text+=c); process.stdin.on('end',()=>resolve(text))
})))
if(reply) console.log(JSON.stringify(reply))
"""
            argv = [node, "--input-type=module", "-e", script]
            obj = dict(toolName="task" if agent else "bash",input=dict(command=command))
        else:
            rules = json.loads((home / paths[tool]).read_text())["yeoyu" if tool=="agy" else "hooks"]
            handlers = rules["PreToolUse"][0 if agent else 1]["hooks"]
            assert len(handlers) == 1 and "if" not in handlers[0], (tool, len(handlers))
            handler = handlers[0]
            argv = ["/bin/sh","-c",handler["command"]]
            obj = dict(toolCall=dict(args=dict(CommandLine=command))) if tool=="agy" else dict(tool_input=dict(command=command))
        return subprocess.check_output(argv,env=env,cwd=work,input=json.dumps(obj),text=True,timeout=5)
    with (state / "dashboard.lock").open("w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        for tool in paths:
            if tool=="omp" and not shutil.which("node"):
                print("Node unavailable, skipping omp runtime fixture")
                continue
            signal(4)
            for cmd in ["echo $(date) npm test", "echo $(echo $(date)) make test", "make $(date) --help",
                        "bash -c 'echo npm test'", "echo '$(npm test)'", "timeout 10 git status",
                        'echo "\\$(npm test)"', "sh -c 'make --help'", "cat <<'EOF'\nmake test\nEOF", "cat <<-END\n\tnpm test\n\tEND",
                        "make --help", "make -n", "xcodebuild -version", "swift test --help",
                        "docker compose up", "pnpm --filter web lint", "npm run buildinfo",
                        'echo "hello\nnpm test later\n"', "echo 'hello\ncargo build\n'",
                        "pwd", "git status", "echo npm test", "cat README.md", "rg 'cargo test'",
                        'echo "OK; npm test later"', "git log --grep='fix; make work'",
                        "cat README.md # ; cargo test", r"echo ok\; npm test later"]:
                assert not call(tool,cmd), (tool, cmd)
            assert not json.loads(ledger.read_bytes())["state"].get("guardResults")
            # Host startup time can outlive a scheduler sample. Refresh the synthetic pressure.
            signal(4)
            for index, cmd in enumerate(["npm test $(date)", "echo $(echo $(cargo test))",
                        "bash -lc 'cd ui && npm test'", "sh -c 'make --help; swift build'",
                        'echo "$(cd src && cargo test)"', "nice -n 12 cargo build",
                        "timeout 30 pnpm build", "poetry run pytest", "uv run python -m pytest",
                        "xcrun --sdk macosx swift test", "go -C ui build", "if true; then make; fi",
                        "env -i MODE=test npm run build", "env -u A cargo test", "mvn clean package",
                        "pnpm dlx vitest run", "cat <<EOF\nplain\nEOF\ncargo test",
                        "cat <<< label\nmake test", "npx tsc", "cargo +stable clippy", "cargo bench", "npm run build:prod", "pnpm --filter app build", "pnpm exec vitest run",
                        "yarn workspace web build", "bun run build", "./gradlew assembleDebug",
                        "./gradlew :app:testDebugUnitTest", "docker compose up --build",
                        "docker compose -f local.yml up -d --build", "make --help && cargo test",
                        "pnpm --filter=web test:ci", "cd 'dir name' && npm run build",
                        "npm run "+chr(92)+"\nbuild", "cargo test", "cd client && npm run build", "/usr/bin/swift test",
                        "pytest -q", "cd client && KEY= MODE=dev npx vite build --outDir tmp",
                        "env MODE=test npm run build", "npm --prefix app run build",
                        "pnpm -C app build", "echo 'unused; note' && pnpm --dir app test"]):
                if index and index % 12 == 0:
                    signal(4)
                assert "YEOYU" in call(tool,cmd), (tool, cmd)
            signal(4)
            assert "YEOYU" in call(tool,secret,True)
            assert "YEOYU" in call(tool,"npm test " + secret + " $(touch SHOULD_NOT_RUN)")
            assert not (work / "SHOULD_NOT_RUN").exists()
            assert secret not in ledger.read_text() and "npm test" not in ledger.read_text()
            signal(1)
            assert not call(tool,"npm test")
            assert json.loads(ledger.read_bytes())["state"]["guardResults"][tool]["allows"] == 1
        # Two independent hosts, one start budget. The mock commands never run.
        signal(1, capacity=1)
        with ThreadPoolExecutor(max_workers=2) as pool:
            replies = list(pool.map(lambda tool: call(tool, "npm test"), ["codex","agy"]))
        assert replies.count("") == 1 and "5s" in "".join(replies)
        summary = json.loads(ledger.read_bytes())["state"]
        assert summary["guardHolds"] == summary["guardAllows"] == 1
        assert set(summary["guardResults"]) == {"codex","agy"}
        print("Concurrent Codex + agy on one slot: 1 pass, 1 hold, retry guidance OK")
        signal(1, disk=2)
        assert "disk free" in call("codex", "npm test")
        signal(1, cpu=99, streak=2)
        assert "CPU 99%" in call("agy", "cargo test")
        signal(1)
        assert not call("codex", "npm test")
    for tool,path in paths.items():
        assert not call(tool,"npm test")
        dest=home / path
        saved=dest.read_bytes()
        dest.write_bytes(saved+b"invalid")
        change(tool,"disable",ok=False)
        assert dest.read_bytes()==saved+b"invalid"
        dest.write_bytes(saved)
        assert change(tool,"disable")==b"off"
        if tool in original:
            assert dest.read_bytes()==original[tool] and dest.stat().st_mode & 0o777 == 0o640
        else:
            assert not dest.exists()
    # Host settings editors rewrite whitespace, reorder keys, and insert unrelated hooks.
    for tool in ("claude", "codex", "agy"):
        dest = home / paths[tool]
        assert change(tool) == b"installed"
        key = "yeoyu" if tool == "agy" else "hooks"
        updated = json.loads(dest.read_bytes())
        updated["note"] = "please protect unrelated values"
        events = updated[key]["PreToolUse"]
        extra = {"matcher": "Read", "hooks": []}
        events.insert(1, extra)
        events.reverse()
        def check_state(data, expected):
            dest.write_bytes(data)
            assert json.loads(run("connect", "status"))[tool] == expected
            if expected == "changed":
                change(tool, "disable", ok=False)
            assert dest.read_bytes() == data
        edited = json.dumps(updated, sort_keys=True, indent=2).encode()
        check_state(edited, "installed")
        check_state(edited.replace(b'"matcher": "^', b'"matcher": "altered', 1), "changed")
        check_state(edited.replace(b'"matcher": "^', b'"matcher": "x", "matcher": "^', 1), "changed")
        donor = events[-1]
        events.append(donor)
        check_state(json.dumps(updated).encode(), "changed")
        events.pop()
        events.pop()
        check_state(json.dumps(updated).encode(), "changed")
        dest.write_bytes(edited)
        assert change(tool, "disable") == b"off"
        updated[key]["PreToolUse"] = [e for e in events if not e["hooks"]]
        assert json.loads(dest.read_bytes()) == updated
        dest.write_bytes(original[tool])
        if tool == "agy":
            change(tool)
            obj = json.loads(dest.read_bytes())
            obj["extra"] = 123
            dest.write_text(json.dumps(obj, sort_keys=True))
            assert change(tool, "disable") == b"off"
            del obj["yeoyu"]
            assert json.loads(dest.read_bytes()) == obj
            dest.write_bytes(original[tool])
    print("Reformatted settings, unrelated hooks, duplicates, tampering and selective removal OK")
    # Reconstruct the previous many-handler registration in two different
    # user files. Exercise the actual receipt and avoid copying personal settings.
    target = home / paths["claude"]
    receipt = target.parent / ".yeoyu-claude-v1.json"
    for existing in [True, False]:
        if not existing:
            target.unlink()
        change("claude")
        installed = target.read_bytes()
        meta = json.loads(receipt.read_bytes())
        start, count = meta["offset"], meta["count"]
        fragment = installed[start:start+count]
        rules = json.loads(installed)["hooks"]["PreToolUse"][1]["hooks"]
        assert len(rules) == 1
        old = [{"type":"command", "if":f"Bash(test{i} *)", "timeout":3,
                "command":"example protect claude-build </dev/null"} for i in range(32)]
        def encode(obj):
            return json.dumps(obj, sort_keys=True, separators=(",", ":")).encode()
        previous = fragment.replace(encode(rules), encode(old))
        assert previous != fragment
        legacy = installed[:start] + previous + installed[start+count:]
        meta.update(count=len(previous), after=sha256(legacy).hexdigest())
        target.write_bytes(legacy)
        receipt.write_bytes(encode(meta))
        assert json.loads(run("connect", "status"))["claude"] == "repair"
        run("connect", "repair", "claude", ok=False)
        target.write_bytes(legacy + b" ")
        change("claude", "repair", ok=False)
        assert target.read_bytes() == legacy + b" " and receipt.read_bytes() == encode(meta)
        target.write_bytes(legacy)
        assert change("claude", "repair") == b"installed"
        assert target.read_bytes() == installed
        change("claude", "repair", ok=False)
        assert change("claude", "disable") == b"off"
        if existing:
            assert target.read_bytes() == original["claude"]
        else:
            assert not target.exists()
            target.write_bytes(original["claude"])
    print("Claude 32 handlers to one, conflict refusal and byte-exact removal OK")
    target=home / paths["codex"]
    for data in [b"[]",b"{",b'{"hooks":false}',b'{"hooks":{},"hooks":{}}', b'{"hooks":{"PreToolUse":null}}']:
        target.write_bytes(data)
        change("codex",ok=False)
        assert target.read_bytes()==data
    target.unlink()
    target.symlink_to(home / paths["claude"])
    change("codex",ok=False)
    assert (home / paths["claude"]).read_bytes()==original["claude"]
    print("User guard: 4 integrations, lossless restore, pressure, light bypass, conflicts, privacy OK")
