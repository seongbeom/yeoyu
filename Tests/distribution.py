"""Smoke-test only the unzipped, relocated product on macOS. No login profile or global hooks."""
import hashlib
import json
from pathlib import Path
import plistlib
import shlex
import shutil
import subprocess
import tempfile
import time
import zipfile

root = Path(__file__).resolve().parents[1]
version = plistlib.loads((root / "Info.plist").read_bytes())["CFBundleShortVersionString"]
archive = root / f"dist/YEOYU-{version}.zip"
digest = hashlib.sha256(archive.read_bytes()).hexdigest()
assert digest == Path(str(archive) + ".sha256").read_text().split()[0]
with zipfile.ZipFile(archive) as zipped:
    files = [item.filename for item in zipped.infolist() if not item.is_dir()]
    framework = "Yeoyu/Yeoyu.app/Contents/Frameworks/Sparkle.framework/"
    resources = "Yeoyu/Yeoyu.app/Contents/Resources/"
    localizations = {resources + lang + ".lproj/InfoPlist.strings"
                     for lang in ("en", "ko", "ja", "zh-Hans")}
    assert {name for name in files if ".lproj/" in name and not name.startswith(framework)} == localizations
    for name in localizations:
        assert zipped.read(name) == (root / "Packaging/InfoPlist.strings").read_bytes()
    assert len([name for name in files if not name.startswith(framework) and name not in localizations]) == 20
    assert framework + "Versions/B/Sparkle" in files
    assert zipped.read("Yeoyu/Yeoyu.app/Contents/Resources/Sparkle-LICENSE.txt") == (
        root / "Packaging/Sparkle-LICENSE.txt").read_bytes()
    assert zipped.read("Yeoyu/LICENSE") == (root / "LICENSE").read_bytes()
    for name in files:
        payload = zipped.read(name)
        for value in ["/Users/", "/private/var/folders/", str(root), str(root.parent),
                      str(Path.home()), "session.log", ".integration/", ".git/", "agent send"]:
            assert value.encode() not in payload, (name, "unexpected personal or log data")
        assert not zipped.getinfo(name).extra

base = root / ".integration"
base.mkdir(exist_ok=True)
home = Path(tempfile.mkdtemp(dir=base))
subprocess.run(["/usr/bin/ditto", "-x", "-k", archive, home], check=True)
folder = home / "Team's Apps"
(home / "Yeoyu").rename(folder)
app = folder / "Yeoyu.app"
exe = app / "Contents/MacOS/orm"
cli = folder / "yeoyu"
manual = folder / "Yeoyu-Manual.pdf"
plugin = app / "Contents/Resources/yeoyu-claude"
manifest = json.loads((plugin / ".claude-plugin/plugin.json").read_text())
assert manifest["name"] == "yeoyu" and manifest["version"] == version
assert (plugin / "hooks/hooks.json").read_bytes() == subprocess.check_output([cli, "claude-plugin-hooks"])
assert manual.resolve() == app / "Contents/Resources/Yeoyu-Manual.pdf"
assert manual.read_bytes() == (root / "output/pdf/Yeoyu-Manual.pdf").read_bytes()
assert manual.read_bytes().startswith(b"%PDF-")
for language in ("en", "ja", "zh-CN"):
    translated = folder / ("Yeoyu-Manual-" + language + ".pdf")
    assert translated.resolve() == app / "Contents/Resources" / translated.name
    assert translated.read_bytes() == (root / "output/pdf" / translated.name).read_bytes()
assert (app / "Contents/Resources/AppIcon.icns").read_bytes().startswith(b"icns")
assert (folder / "orm").resolve() == exe
assert cli.is_symlink() and cli.resolve() == exe
assert plistlib.loads((app / "Contents/Info.plist").read_bytes())["LSMinimumSystemVersion"] == "13.0"
subprocess.run(["codesign", "--verify", "--deep", "--strict", "--all-architectures", app], check=True)
subprocess.run(["lipo", exe, "-verify_arch", "arm64", "x86_64"], check=True)
# Verify the localized display name that macOS resolves after relocation.
display = subprocess.check_output([
    "/usr/bin/swift", "-e",
    "import Foundation; print(FileManager.default.displayName(atPath: CommandLine.arguments[1]))",
    str(app)
], text=True).strip()
assert display in ("YEOYU", "YEOYU.app"), display
print("ZIP", digest, len(files), "files · relocated · signature · arm64+x86_64 · privacy OK", flush=True)

project = home / "private-fixture"
project.mkdir()
(project / "Package.swift").touch()
ledger = home / "Library/Application Support/Yeoyu/ledger-v1.json"
env = dict(HOME=str(home), PATH="/usr/bin:/bin")
# The host may run IDEs. Deny access to the optional adapter and allow execution
# only of this moved binary and the tiny system utilities used by these probes.
policy = f"""(version 1) (allow default) (deny network*)
(deny file-read* (subpath "/Applications/Orca.app") (subpath "/opt/homebrew") (subpath "/usr/local"))
(deny process-exec)
(allow process-exec (literal {json.dumps(str(exe))}) (literal "/bin/sleep")
 (literal "/bin/echo") (literal "/usr/bin/true") (literal "/usr/bin/printf"))"""
prefix = ["/usr/bin/sandbox-exec", "-p", policy]
def invoke(*args, want=0, cwd=project, extra=None):
    p = subprocess.run([*prefix, cli, *args], env={**env, **(extra or {})}, cwd=cwd,
                       capture_output=True, timeout=20, text=True)
    assert p.returncode == want, (args[0], p.returncode, p.stderr)
    return p.stdout.strip()

def report(action):
    return json.loads(invoke(action))

# No Git, network or access to the optional adapter. Exercise a linked
# worktree, including a path with spaces, without writing scheduler state.
main_tree = home / "disk fixture"
peer = home / "linked fixture"
peer.mkdir()
record = main_tree / ".git/worktrees/topic"
record.mkdir(parents=True)
(record / "gitdir").write_text(str(peer / ".git") + "\n")
(peer / ".git").write_text("gitdir: " + str(record) + "\n")
cache = peer / "node_modules"
cache.mkdir()
blob = cache / "private-name"
blob.write_bytes(b"x" * 32768)
disk = invoke("disk", "--worktrees", cwd=main_tree)
assert all(value not in disk for value in (main_tree.name, str(home), peer.name, blob.name))
disk = json.loads(disk)
assert len(disk["folders"]) == 2 and disk["skipped"] == 0
assert all(not row["partial"] for row in disk["folders"])
assert sum(row["categories"].get("dependencies", 0) for row in disk["folders"]) == blob.stat().st_blocks * 512
assert len(report("disk")["folders"]) == 1 and not ledger.exists()
invoke("disk", "/", want=75)
print("Worktrees · anonymous disk report · no Git, state or network OK", flush=True)
plain = invoke("instructions")
assert "yeoyu" not in plain and "직접 실행" in plain and str(home) not in plain and str(folder) not in plain
local = invoke("instructions", "--local")
assert local == plain and str(home) not in local
preview = json.loads(invoke("plan", "job", "--", "/bin/echo", "preview-marker"))
assert preview["limit"] == 1 and "preview-marker" not in str(preview)
assert not ledger.exists()
assert report("check")["enabled"]
before = ledger.read_bytes()
preview = json.loads(invoke("plan", "batch", "--max", "6", "--memory-mib", "1048576",
                            "--", "/bin/echo", "preview-marker", ":::", "/usr/bin/true"))
assert preview["limit"] == 2 and preview["wouldGrant"] == 0 and preview["queuePosition"] == 1
assert preview["minimumApplied"] and preview["estimateMiB"] == 1048576
assert ledger.read_bytes() == before
invoke("run", "job", "--memory-mib", "1048576", "--timeout", "0", "--", "/usr/bin/true", want=75)
assert not report("status")["jobs"]
print("read-only plan · explicit memory floor · timeout returned reservation OK", flush=True)
assert ledger.is_file() and ledger.stat().st_mode & 0o777 == 0o600
assert report("agents") == dict.fromkeys(
    ["codex", "claude", "agy", "gemini", "cursor-agent", "copilot", "opencode", "aider", "goose", "amp", "omp", "ollama"], False)
assert not report("doctor")["sessions"]
assert "대기" in invoke("explain")
assert report("sessions")["localAgents"] == 0
assert json.loads(invoke("sessions", "--orca"))["orcaPanes"] == 0
literal = "$(touch should-not-exist); & | * ' literal-marker"
assert invoke("run", "--", "printf", "%s %s", literal, ":::",
              extra={"TEST_TOKEN": "environment-marker"}) == literal + " :::"
assert not (project / "should-not-exist").exists()
assert report("status")["history"]["job"]["peak"] != 512
assert any("최고 RSS" in item["detail"] for item in report("history"))
assert "YEOYU(여유)" in invoke("help")
assert "YEOYU" in subprocess.check_output([*prefix, folder / "orm", "help"], text=True, env=env)
info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
assert info["CFBundleName"] == info["CFBundleDisplayName"] == "YEOYU"
assert app.stem == "Yeoyu"  # Preserve the existing bundle path, including on case-sensitive volumes.
assert info["CFBundleShortVersionString"] == version
assert info["CFBundleIdentifier"] == "local.yeoyu.monitor"
assert info["SURequireSignedFeed"] and info["SUVerifyUpdateBeforeExtraction"]
assert info["SURequireFeedBundleIdentifier"] and info["SUFeedURL"].startswith("https://")
assert not info["SUEnableAutomaticChecks"] and not info["SUAutomaticallyUpdate"]
assert "@rpath/Sparkle.framework" in subprocess.check_output(["otool", "-L", exe], text=True)
assert not (home / ".codex").exists()
(home / ".git").mkdir()
invoke("codex-enable", cwd=home, want=75)
assert not (home / ".codex").exists()
assert not (home / ".claude").exists()
invoke("agy-enable", cwd=home, want=75)
assert not (home / ".agents").exists()
(project / ".git").mkdir()
invoke("codex-enable", extra={"CODEX_HOME": str(project / ".codex")}, want=75)
assert not (project / ".codex").exists()
hook = json.loads(invoke("claude-settings"))["hooks"]["SessionStart"][0]["hooks"][0]["command"]
program, *options = shlex.split(hook)
assert Path(program).resolve() == exe.resolve() and options == ["hook", "start"]
assert set(json.loads(invoke("claude-settings"))["hooks"]) == {"SessionStart"}
assert set(json.loads(invoke("codex-hooks"))["hooks"]) == {"SessionStart"}
assert not invoke("hook","bash")
assert str(folder) not in invoke("hook","start")
assert not (project / ".agents").exists()
assert "injectSteps" in json.loads(invoke("hook", "agy-start"))
assert not (home / ".gemini").exists()
print("clean HOME · system PATH · no adapter, jq or agent execution · literal argv OK", flush=True)
capture = home / "shared.png"
viewer = subprocess.Popen([*prefix, exe, "dashboard", "--capture", capture], env=env, cwd=project)
# Finish the first wave before the second system sample. A long first wave
# would test when unrelated host pressure happens to subside.
jobs = [subprocess.Popen([*prefix, cli, *cmd], cwd=project, env=env) for cmd in [
    ["run", "--", "/bin/sleep", "15"],
    ["batch", "--max", "1", "--", "/usr/bin/true", ":::", "/bin/sleep", "15"]
]]
time.sleep(5)
state = report("status")
assert len(state["jobs"]) == 2 and sum(j["granted"] for j in state["jobs"]) >= 1
projects = [p for p in report("projects")["projects"] if p["project"] == project.name]
assert len(projects) == 1 and projects[0]["managedRoots"] == sum(j["granted"] for j in state["jobs"])
summary = invoke("report")
assert json.loads(summary)["enabled"]
for token in ("job", "pid", "session", "detail", project.name, str(home), "preview-marker",
              "environment-marker", "literal-marker", *(j["id"] for j in state["jobs"])):
    assert token not in summary
assert viewer.wait(timeout=20) == 0
assert capture.read_bytes().startswith(b"\x89PNG")
# Respect the production wait budget if this Mac enters real memory pressure.
results = [p.wait(timeout=160) for p in jobs]
assert results == [0, 0], results
end = report("status")
assert not end["jobs"]
assert sum(d["detail"].startswith("batch ") and "1개 시작" in d["detail"] for d in report("history")) == 2
assert len(end["samples"]) >= 3 and end["samples"][-1]["cpu"] >= 0
assert all(word not in ledger.read_text() for word in [
    project.name, str(home), "literal-marker", "TEST_TOKEN", "environment-marker", "/bin/sleep"])
print("concurrent managed roots", projects[0]["managedRoots"], "samples", len(end["samples"]),
      "released all · next batch reallocated · history OK")
shutil.copyfile(capture, base / "shared.png")
analysis = home / "analysis.png"
invoke("dashboard", "--capture-analysis", str(analysis))
shutil.copyfile(analysis, base / "analysis.png")
print("anonymized current and historical resource report · forecast panel OK", flush=True)

# Use another private HOME with a legacy ledger, without accessing the real one.
legacy = home / "legacy"
old = legacy / "Library/Application Support/OrcaResources/ledger-v1.json"
old.parent.mkdir(parents=True, mode=0o700)
fixture = json.loads(ledger.read_text())
fixture["state"]["enabled"] = False
old.write_text(json.dumps(fixture))
previous = json.loads(invoke("status", extra={"HOME": str(legacy)}))
assert not previous["enabled"] and previous["history"] == end["history"]
assert not (old.parent.parent / "Yeoyu").exists()
# Render first use separately from the active batch, without running two dashboards.
fresh = home / "first-use"
fresh.mkdir()
welcome = fresh / "welcome.png"
invoke("dashboard", "--capture", str(welcome), extra={"HOME": str(fresh)})
shutil.copyfile(welcome, base / "welcome.png")
print("legacy state and disabled setting retained · shared image .integration/shared.png")

for pane in ("orca", "tools", "diagnostics", "disk"):
    snapshot = home / (pane + ".png")
    invoke("dashboard", "--capture-" + pane, str(snapshot), extra={"HOME": str(fresh)})
    assert snapshot.read_bytes().startswith(b"\x89PNG")
    shutil.copyfile(snapshot, base / snapshot.name)
print("Orca instructions and agent launcher previews OK")
