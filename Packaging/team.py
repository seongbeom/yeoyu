"""Package a verified app, offline Homebrew tap and bilingual site without publishing."""
from pathlib import Path
import hashlib
import html
import plistlib
import re
import subprocess
import sys
import tempfile
import zipfile

root = Path(__file__).resolve().parents[1]
dist = root / "dist"
release = Path(sys.argv[1]).resolve() if len(sys.argv) == 2 else dist
info = plistlib.loads((root / "Info.plist").read_bytes())
version = info["CFBundleShortVersionString"]
build = info["CFBundleVersion"]
archive = f"YEOYU-{version}.zip"
folder = f"YEOYU-Team-{version}-{build}"
docs = root / "docs"


def digest(data):
    return hashlib.sha256(data).hexdigest()


def team_page(lang):
    en = lang == "en"
    content = (docs / ("en.html" if en else "index.html")).read_text()
    headline = "Team preview" if en else "팀 미리보기"
    instructions = ("In Terminal, open the extracted folder containing yeoyu-team.bundle. Keep it in place while installed. Requires Homebrew and Xcode 15+. Run the following after reviewing the checksum and contents."
                    if en else "Homebrew와 Xcode 15 이상이 필요합니다. 압축을 푼 폴더를 보관할 위치로 옮기세요. 설치 중에는 이 폴더를 유지하세요. yeoyu-team.bundle이 있는 폴더에서 터미널을 열고 출처와 내용을 확인한 뒤 아래 명령을 실행하세요.")
    alternative = ("The ZIP build uses an ad hoc signature. It may be blocked by macOS. Keep your security settings unchanged."
                   if en else "앱 ZIP은 임시 서명이며 Apple 공증이 없습니다. macOS가 실행을 차단하면 보안 설정을 그대로 유지하세요.")
    guide = (root / "Packaging/TEAM.md").read_text()
    commands = guide.split("`"*3 + "sh\n", 1)[1].split("\n" + "`"*3, 1)[0]
    intro = f"""    <section id="start">
      <div class="wrap setup">
        <div><div class="eyebrow">{headline} · {version} ({build})</div>
          <h2>Homebrew</h2>
          <p>{instructions}</p>
          <a class="link" href="../START-KO.txt">설치 · 업데이트 · 제거 안내</a></div>
        <div><div class="terminal"><div>Terminal<button id="copy">{"Copy" if en else "명령 복사"}</button></div>
        <pre id="commands">{html.escape(commands)}</pre></div>
        <p class="fine">{alternative}</p></div>
      </div>
    </section>
"""
    return content[:content.index('    <section id="start">')] + intro + content[content.index('    <section class="wrap release"'):]


subprocess.run(["shasum", "-a", "256", "-c", archive + ".sha256"], cwd=release, check=True)
with zipfile.ZipFile(release / archive) as package:
    assert plistlib.loads(package.read("Yeoyu/Yeoyu.app/Contents/Info.plist")) == info
    assert package.read("Yeoyu/Yeoyu.app/Contents/Resources/Yeoyu-Manual.pdf") == (root / "output/pdf/Yeoyu-Manual.pdf").read_bytes()
subprocess.run(["python3", "Packaging/brew-tap.py"], cwd=root, check=True)
payload = {name: (release / name).read_bytes() for name in [archive, archive + ".sha256"]}
payload["yeoyu-team.bundle"] = (dist / "yeoyu-team.bundle").read_bytes()
for manual in ("Yeoyu-Manual.pdf", "Yeoyu-Manual-en.pdf", "Yeoyu-Manual-ja.pdf", "Yeoyu-Manual-zh-CN.pdf"):
    payload[manual] = (root / "output/pdf" / manual).read_bytes()
guide = (root / "Packaging/TEAM.md").read_text().replace("[English](../README.en.md)", "English · site/en.html")
payload["START-KO.txt"] = guide.encode()
payload["README.html"] = ("""<!doctype html><html lang="ko"><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>YEOYU · 팀 설치 안내</title>
<style>body{max-width:900px;margin:32px auto;padding:0 20px;background:#101d32;color:#eef6ff;
font:17px/1.7 -apple-system,BlinkMacSystemFont,sans-serif;word-break:keep-all}
a{color:#9eddff;margin-right:20px}img{width:100%;display:block;margin:26px 0}h1{letter-spacing:-.04em}
pre{font:inherit;white-space:pre-wrap;overflow-wrap:anywhere}h2{margin-top:42px}</style>
<h1>YEOYU · 팀 설치 안내</h1>
<a href="site/index.html">작업 조절 체험</a><a href="site/en.html">English</a>
<a href="Yeoyu-Manual.pdf">매뉴얼 PDF</a><a href="START-KO.txt">설치 안내 원본</a>
<img src="site/sessions-dark.png" alt="가상 데이터를 사용한 메인 화면">
<pre>""" + html.escape(guide.split("\n", 4)[-1]).replace("`"*3+"sh","").replace("`", "").replace("## ", "") +
    "</pre></html>").encode()
payload["LICENSE"] = (root / "LICENSE").read_bytes()
payload["OPEN-SOURCE.txt"] = (root / "Packaging/OPEN-SOURCE.txt").read_bytes()
for lang, filename in [("ko", "index.html"), ("en", "en.html")]:
    payload["site/" + filename] = team_page(lang).encode()
for filename in ["manual.html", "manual.en.html", "manual.ja.html", "manual.zh-CN.html", "site.css", "site.js", "sitemap.xml"]:
    payload["site/" + filename] = (docs / filename).read_bytes()
for filename, data in list(payload.items()):
    if filename.startswith("site/") and filename.endswith(".html"):
        for key, name in re.findall(r'(href|src|data-image)="([^"]+)"', data.decode()):
            if key == "data-image":
                name += ".png"
            if ":" in name or "#" in name or name == "../START-KO.txt":
                continue
            assert Path(name).name == name
            if "site/" + name not in payload:
                payload["site/" + name] = (docs / name).read_bytes()
payload["SHA256SUMS"] = "".join(f"{digest(payload[name])}  {name}\n" for name in sorted(payload)).encode()
with tempfile.TemporaryDirectory(dir=dist) as tmp:
    path = Path(tmp) / (folder + ".zip")
    with zipfile.ZipFile(path, "w") as package:
        for name, data in sorted(payload.items()):
            assert str(Path.home()).encode() not in data
            entry = zipfile.ZipInfo(folder + "/" + name, (2024, 1, 1, 0, 0, 0))
            entry.external_attr = 0o100644 << 16
            package.writestr(entry, data, compress_type=zipfile.ZIP_DEFLATED)
    line = f"{digest(path.read_bytes())}  {path.name}\n"
    path.replace(dist / path.name)
    (dist / (path.name + ".sha256")).write_text(line)
    print(line, end="")
