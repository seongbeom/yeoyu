"""Build a portable local Homebrew tap from a small allowlist. No git history or network."""
from pathlib import Path
import argparse
import re
import gzip
import hashlib
import plistlib
import subprocess
import tarfile
import tempfile

parser = argparse.ArgumentParser()
parser.add_argument("--release", action="store_true", help="write release source, checksum and public formula")
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
version = plistlib.loads((root / "Info.plist").read_bytes())["CFBundleShortVersionString"]
target = root / "dist" / "yeoyu-team.bundle"
target.parent.mkdir(exist_ok=True)
files = ["Info.plist", "Package.swift", "build.sh", "LICENSE", "Packaging/Icon.swift",
         "Packaging/InfoPlist.strings", "Packaging/START-KO.txt", "Packaging/OPEN-SOURCE.txt",
         "output/pdf/Yeoyu-Manual.pdf", "output/pdf/Yeoyu-Manual-en.pdf",
         "output/pdf/Yeoyu-Manual-ja.pdf", "output/pdf/Yeoyu-Manual-zh-CN.pdf"]
files += [str(path.relative_to(root)) for base in ("Sources", "Tests/ManagerTests")
          for path in sorted((root / base).rglob("*")) if path.suffix in {".swift", ".h", ".c"}]

with tempfile.TemporaryDirectory(dir=target.parent) as temp:
    work = Path(temp)
    source = work / f"yeoyu-{version}.tar.gz"
    with gzip.GzipFile(filename=str(source), mode="wb", mtime=0) as compressed:
        with tarfile.open(fileobj=compressed, mode="w", format=tarfile.GNU_FORMAT) as archive:
            for name in files:
                path = root / name
                assert not path.is_symlink() and path.is_file()
                item = tarfile.TarInfo("yeoyu/" + name)
                item.mode = 0o755 if name == "build.sh" else 0o644
                item.size = path.stat().st_size
                with path.open("rb") as handle:
                    archive.addfile(item, handle)
    digest = hashlib.sha256(source.read_bytes()).hexdigest()
    if args.release:
        public = root / "Formula/yeoyu.rb"
        text = public.read_text()
        url = f"https://github.com/seongbeom/yeoyu/releases/download/v{version}/{source.name}"
        for key, value in (("url", url), ("version", version), ("sha256", digest)):
            text, count = re.subn(rf'^  {key} "[^"]+"$', f'  {key} "{value}"', text, flags=re.M)
            if count != 1:
                raise SystemExit(f"Expected one {key} in formula")
        source.replace(target.parent / source.name)
        (target.parent / (source.name + ".sha256")).write_text(f"{digest}  {source.name}\n")
        public.write_text(text)
        print(digest, source.name)
        raise SystemExit(0)
    formula = work / "Formula/yeoyu.rb"
    formula.parent.mkdir()
    formula.write_text(f'''class Yeoyu < Formula
  desc "Monitor AI coding agents and manage build load on macOS"
  homepage "https://seongbeom.github.io/yeoyu/"
  url "file://#{{URI::DEFAULT_PARSER.escape(File.expand_path("../{source.name}", __dir__))}}"
  version "{version}"
  sha256 "{digest}"
  license "MIT"

  depends_on xcode: ["15.0", :build]
  depends_on macos: :ventura

  def install
    ENV["YEOYU_BUILD_JOBS"] = "1"
    system "./build.sh", "--homebrew"
    prefix.install "dist/Yeoyu/Yeoyu.app"
    bin.install_symlink prefix/"Yeoyu.app/Contents/MacOS/orm" => "yeoyu"
    doc.install "Packaging/OPEN-SOURCE.txt"
  end

  def caveats
    <<~EOS
      Open the menu bar app with: open "$(brew --prefix yeoyu)/Yeoyu.app"
      This team build uses optional update notices. Install new builds from the team tap.
    EOS
  end

  test do
    assert_match "codex", shell_output("#{{bin}}/yeoyu connect status")
  end
end
''')
    env = dict(PATH="/usr/bin:/bin", HOME=str(work), GIT_CONFIG_NOSYSTEM="1",
               GIT_AUTHOR_DATE="2024-01-01T00:00:00Z", GIT_COMMITTER_DATE="2024-01-01T00:00:00Z")
    def git(*args):
        subprocess.run(["git", "-c", "user.name=YEOYU", "-c", "user.email=team@example.invalid",
                        *args], cwd=work, env=env, check=True)
    git("init", "--template=", "-b", "main", "-q")
    git("add", "Formula/yeoyu.rb", source.name)
    git("commit", "-qm", f"YEOYU {version} source distribution")
    git("bundle", "create", "team.bundle", "HEAD", "refs/heads/main")
    (work / "team.bundle").replace(target)
print(f"{hashlib.sha256(target.read_bytes()).hexdigest()}  {target.name}")
