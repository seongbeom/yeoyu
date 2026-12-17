"""Read-only checks by default. Only stage and publish write to GitHub."""
import argparse
from hashlib import sha256
import json
import os
from pathlib import Path
import plistlib
import re
import subprocess
import tarfile
import tempfile
import xml.etree.ElementTree as ET
import zipfile

ROOT = Path(__file__).resolve().parents[1]
os.chdir(ROOT)
REPO = "seongbeom/yeoyu"
URL = "https://github.com/" + REPO
INFO = plistlib.loads(Path("Info.plist").read_bytes())
VERSION = INFO["CFBundleShortVersionString"]
BUILD = INFO["CFBundleVersion"]
TAG = "v" + VERSION
BASE = URL + "/releases/download/" + TAG + "/"
APP = f"YEOYU-{VERSION}.zip"
UPDATE = f"YEOYU-{VERSION}-update.zip"
SOURCE = f"yeoyu-{VERSION}.tar.gz"
FILES = [name + ext for name in (APP, UPDATE, SOURCE) for ext in ("", ".sha256")]
DIST = Path("dist")
SPARKLE = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"


def require(condition, message):
    if not condition:
        raise SystemExit(message)


def output(*args):
    return subprocess.check_output(args, text=True).strip()


def run(*args):
    subprocess.run(args, check=True)


def api(path):
    return json.loads(output("gh", "api", f"repos/{REPO}/{path}"))


def digest(path):
    return sha256(path.read_bytes()).hexdigest()


def metadata():
    require(re.fullmatch(r"\d+\.\d+\.\d+", VERSION) and BUILD.isdecimal(), "Invalid version")
    notes = json.loads(Path("docs/update.json").read_text())
    item = ET.parse("docs/appcast.xml").find("./channel/item")
    require(notes["version"] == VERSION and item.findtext(SPARKLE + "shortVersionString") == VERSION
            and item.findtext(SPARKLE + "version") == BUILD
            and item.findtext("description") == "\n\n".join(notes["notes"])
            and item.find("enclosure").get("url") == BASE + UPDATE, "Stale update feed or notes")
    formula = Path("Formula/yeoyu.rb").read_text()
    require(f'url "{BASE}{SOURCE}"' in formula and f'version "{VERSION}"' in formula,
            "Stale Homebrew formula")
    for page in ["docs/index.html", "docs/en.html", "README.md", "README.en.md",
                 "README.ja.md", "README.zh-CN.md"]:
        require(URL + "/releases/tag/" + TAG in Path(page).read_text(), f"Stale release link in {page}")
    require(f"## {VERSION} " in Path("CHANGELOG.md").read_text(), "Missing changelog entry")
    return re.search(r'^  sha256 "([0-9a-f]{64})"$', formula, re.M)[1]


def check(folder):
    brew_hash = metadata()
    for name in (APP, UPDATE, SOURCE):
        expected = digest(folder / name)
        require((folder / (name + ".sha256")).read_text() == f"{expected}  {name}\n",
                "Bad checksum for " + name)
    require(digest(folder / SOURCE) == brew_hash, "Incorrect Homebrew digest")
    with tarfile.open(folder / SOURCE) as archive:
        members = archive.getmembers()
        paths = set()
        for member in members:
            path = Path(member.name)
            require(member.isfile() and path.parts[0] == "yeoyu" and ".." not in path.parts,
                    "Unexpected source entry")
            relative = path.relative_to("yeoyu")
            require(relative not in paths and archive.extractfile(member).read() == relative.read_bytes(),
                    f"Source mismatch: {relative}")
            paths.add(relative)
        required = {Path("Info.plist"), Path("build.sh"), Path("Package.swift")}
        required.update(path for path in Path("Sources").rglob("*") if path.suffix in {".swift", ".c", ".h"})
        require(required <= paths, "Incomplete source")
    with zipfile.ZipFile(folder / APP) as full, zipfile.ZipFile(folder / UPDATE) as update:
        names = {name[6:] for name in full.namelist() if name.startswith("Yeoyu/Yeoyu.app/")}
        require(names == set(update.namelist()) and len(names) == len(update.namelist()),
                "Update contents differ from the app")
        for name in names:
            require(full.read("Yeoyu/" + name) == update.read(name), "Mismatched app bytes")
        require(plistlib.loads(update.read("Yeoyu.app/Contents/Info.plist")) == INFO, "Stale bundle")
    run("python3", "Tests/verify_feed.py", "--archive", folder / UPDATE)
    print("Verified all six assets", TAG, "build", BUILD)


def check_remote():
    brew_hash = metadata()
    data = api("releases/latest")
    require(data["tag_name"] == TAG, "Latest release differs from the app version")
    assets = {row["name"]: row for row in data["assets"]}
    require(set(assets) == set(FILES), "Missing or unexpected assets")
    for name in FILES:
        row = assets[name]
        require(row["state"] == "uploaded" and row["size"] > 0 and row["browser_download_url"] == BASE + name,
                "Incomplete public asset " + name)
    require(assets[SOURCE]["digest"] == "sha256:" + brew_hash, "Published formula digest mismatch")
    return assets


def verify_priority():
    # Run the exact archive being published. No user settings, sessions or hooks.
    with tempfile.TemporaryDirectory() as temp:
        run("ditto", "-x", "-k", DIST / APP, temp)
        app = Path(temp) / "Yeoyu/Yeoyu.app"
        run("codesign", "--verify", "--deep", "--strict", "--all-architectures", app)
        cli = app / "Contents/MacOS/orm"
        result = json.loads(subprocess.check_output(
            [cli, "doctor", "--priority"], cwd=temp, timeout=15,
            env={"HOME": temp, "PATH": "/usr/bin:/bin"}))
        require(result["normal"] == result["restored"] == 31 and result["background"] == 4
                and result["disconnectRestored"] and result["staleSkipped"]
                and result["simulatedPressureCycle"], "Darwin priority restoration failed")
        print("Packaged app passed normal, background, restoration and disconnect checks")


def release_head():

    require(output("git", "branch", "--show-current") == "main" and not output("git", "status", "--porcelain"),
            "Commit the release on clean main first")
    require(output("git", "remote", "get-url", "--push", "origin") in (URL, URL + ".git", "git@github.com:" + REPO + ".git"),
            "Unexpected push destination")
    head = output("git", "rev-parse", "HEAD")
    run("git", "fetch", "origin", "main")
    run("git", "merge-base", "--is-ancestor", "origin/main", head)
    return head


def stage():
    head = release_head()
    ref = f"refs/heads/verify/{head[:12]}"
    run("git", "push", "origin", f"{head}:{ref}")
    print("Check this commit before publishing:", head)


def require_quality(head):
    # Check the latest run of this repository's workflow, not any status
    # someone happened to name "check" on a pull request.
    runs = api(f"actions/workflows/quality.yml/runs?event=push&head_sha={head}&per_page=1")["workflow_runs"]
    require(runs and runs[0]["head_sha"] == head and runs[0]["conclusion"] == "success"
            and runs[0]["head_branch"] in ("main", f"verify/{head[:12]}"),
            "Stage this commit and wait for Quality to pass before publishing")
    jobs = api(f"actions/runs/{runs[0]['id']}/jobs")["jobs"]
    require(any(job["name"] == "check" and job["conclusion"] == "success"
                and job["head_sha"] == head for job in jobs), "Required check did not pass")


def publish():
    head = release_head()
    require_quality(head)
    check(DIST)
    verify_priority()
    previous = plistlib.loads(subprocess.check_output(["git", "show", "origin/main:Info.plist"]))
    if output("git", "rev-parse", "origin/main") != head:
        require(int(BUILD) > int(previous["CFBundleVersion"]) and
                tuple(map(int, VERSION.split("."))) > tuple(map(int, previous["CFBundleShortVersionString"].split("."))),
                "Increase both the version and the build number")
    ref = "refs/tags/" + TAG
    remote = output("git", "ls-remote", "origin", ref)
    if remote:
        require(remote.split()[0] == head, "Tag already identifies another commit")
    else:
        run("git", "push", "origin", f"{head}:{ref}")
    if api("releases/latest")["tag_name"] != TAG:
        section = Path("CHANGELOG.md").read_text().split("## " + VERSION + " ", 1)[1].split("\n## ", 1)[0]
        body = section.split("\n", 1)[1].strip().replace("](docs/", f"]({URL}/blob/{TAG}/docs/")
        body += "\n\nmacOS 13+ · Apple Silicon & Intel · Ad hoc signed, not notarized. "
        body += f"Download {APP}. The update ZIP is for Sparkle only. [Installation]({URL}/blob/{TAG}/README.md)"
        run("gh", "release", "create", TAG, "--repo", REPO, "--verify-tag", "--latest",
            "--title", f"YEOYU {VERSION}", "--notes", body, *(DIST / f for f in FILES))
    assets = check_remote()
    for name in FILES:
        require(assets[name]["digest"] == "sha256:" + digest(DIST / name), "Remote digest mismatch: " + name)
    with tempfile.TemporaryDirectory() as temp:
        run("gh", "release", "download", TAG, "--repo", REPO, "--dir", temp)
        check(Path(temp))
    # Only expose the appcast after validating the public downloads.
    run("git", "push", "origin", f"{head}:refs/heads/main")
    run("git", "fetch", "origin", "tag", TAG)


def audit():
    check_remote()
    run("git", "diff", "--exit-code", "--stat", TAG, "HEAD", "--", "Sources", "Info.plist",
        "build.sh", "Package.swift", "Formula", "docs/update.json", "docs/appcast.xml",
        "Packaging/InfoPlist.strings", "Packaging/Icon.swift", "output/pdf")
    print("Published release and tracked product match", TAG)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("action", nargs="?", choices=["check", "stage", "publish", "audit"], default="check")
    action = parser.parse_args().action
    if action == "publish":
        publish()
    elif action == "stage":
        stage()
    elif action == "audit":
        audit()
    else:
        check(DIST)
        verify_priority()
