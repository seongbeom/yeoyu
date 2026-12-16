"""Offline checks for links, CLI examples, the app version and bundled manual."""
from html.parser import HTMLParser
from pathlib import Path
from urllib.parse import urlsplit, unquote
import plistlib
import re
import subprocess

ROOT = Path(__file__).resolve().parents[1]
version = plistlib.loads((ROOT / "Info.plist").read_bytes())["CFBundleShortVersionString"]
errors = []


def require(ok, message):
    if not ok:
        errors.append(message)


def local_link(source, link):
    url = urlsplit(link)
    if url.scheme or url.netloc or not url.path:
        return
    target = (source.parent / unquote(url.path)).resolve()
    require(ROOT in target.parents and target.exists(), f"{source.name}: broken link {link}")


class Assets(HTMLParser):
    def __init__(self, source):
        super().__init__()
        self.source = source

    def handle_starttag(self, tag, attrs):
        for key, value in attrs:
            if key in ("href", "src"):
                local_link(self.source, value)
            if key == "data-image":
                local_link(self.source, value + ".png")


for doc in [*ROOT.glob("*.md"), *ROOT.glob("docs/*.md"), *ROOT.glob("docs/*.html")]:
    content = doc.read_text()
    if doc.suffix == ".md":
        for link in re.findall(r"\]\(([^)\s]+)\)", content):
            local_link(doc, link)
    else:
        Assets(doc).feed(content)

for name in ["README.md", "README.en.md", "README.ja.md", "README.zh-CN.md",
             "Packaging/START-KO.txt", "Packaging/OPEN-SOURCE.txt", "docs/manual.html",
             "docs/index.html", "docs/usage.md", "docs/verification.md"]:
    content = (ROOT / name).read_text()
    require(version in content, f"{name}: missing current version {version}")
    for filename in re.findall(r"YEOYU-([\d.]+)\.zip", content):
        require(filename == version, f"{name}: stale ZIP example {filename}")
    if name.startswith("README"):
        for term in ["docs/disk.png", "disk --worktrees", "GitHub Pages", "./verify.sh"]:
            require(term in content, f"{name}: missing {term}")

manual = (ROOT / "docs/manual.html").read_text()
pages = manual.count("<article>")
for page in range(1, pages + 1):
    require(f"{page:02}　/　{pages:02}" in manual, f"manual: footer {page}")
pdf = ROOT / "output/pdf/Yeoyu-Manual.pdf"
subprocess.run(["/usr/bin/swift", "-e", """
import PDFKit
guard let pdf = PDFDocument(url: URL(fileURLWithPath: CommandLine.arguments[1])),
  pdf.pageCount == Int(CommandLine.arguments[2]),
  (0..<pdf.pageCount).allSatisfy({ pdf.page(at: $0)?.string?.contains(CommandLine.arguments[3]) == true })
else { print("PDF page count or version mismatch"); exit(1) }
""", str(pdf), str(pages), version], check=True)
if errors:
    raise SystemExit("\n".join(errors))
print(f"Docs OK · {version} · 4 languages · {pages} manual pages · local links")
