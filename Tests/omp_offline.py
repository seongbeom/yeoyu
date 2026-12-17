"""Exercise the session-only omp callback in a Node host with synthetic events."""
import fcntl
from pathlib import Path
import shutil
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
node = shutil.which("node")
assert node, "Node is required only for this optional check"
binary = root / "dist/Yeoyu/yeoyu"
with tempfile.TemporaryDirectory() as tmp:
    home = Path(tmp)
    stub = home / "omp"
    stub.write_text("""#!/bin/sh
set -eu
test "$1" = --extension
exec "$FIXTURE_NODE" host.mjs "$2"
""")
    stub.chmod(0o700)
    # A getter makes the test fail if the extension ever touches the input.
    (home / "host.mjs").write_text("""
import { readFileSync, writeFileSync } from 'node:fs'
import assert from 'node:assert/strict'
const code = readFileSync(process.argv[2], 'utf8')
const extension = await import('data:text/javascript;base64,' + Buffer.from(code).toString('base64'))
let handler
extension.default({ on(name, callback) { assert.equal(name, 'tool_call'); handler = callback } })
function event(toolName) {
  return { toolName, get input() { throw new Error('private input accessed') } }
}
if (!process.argv[3]) assert.equal(handler(event('bash')), undefined)
assert.equal(handler(event('read')), undefined)
const file = 'Library/Application Support/Yeoyu/ledger-v1.json'
const ledger = JSON.parse(readFileSync(file, 'utf8'))
ledger.state.samples.at(-1).pressure = 4
writeFileSync(file, JSON.stringify(ledger))
assert.equal(handler(event('task')).block, true)
if (process.argv[3]) assert.equal(handler(event('bash')).block, true)
console.log("omp", process.argv[3] ? "task and shell" : "task", "without reading input")
""")
    env = dict(HOME=tmp, FIXTURE_NODE=node, PATH="/usr/bin:/bin")
    args = ["/usr/bin/sandbox-exec","-p","(version 1) (allow default) (deny network*)",
            binary,"agent","omp","--protect","--executable",stub]
    state = home / "Library/Application Support/Yeoyu"
    state.mkdir(mode=0o700, parents=True)
    with (state / "dashboard.lock").open("w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        subprocess.run(args, check=True, cwd=home, env=env, timeout=20)
        stub.write_text(stub.read_text().replace('host.mjs "$2"', 'host.mjs "$2" full'))
        args[args.index("--protect")] = "--protect-all"
        (state / "ledger-v1.json").unlink()
        subprocess.run(args, check=True, cwd=home, env=env, timeout=20)
    log = (home / "Library/Application Support/Yeoyu/ledger-v1.json").read_text()
    assert "tool_call" not in log and str(home) not in log
