"""Offline checks for links, CLI examples, the app version and bundled manual."""
from html.parser import HTMLParser
from pathlib import Path
from urllib.parse import urlsplit, unquote
import json
import plistlib
import re
import subprocess
import xml.etree.ElementTree as ET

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
        self.ids = set()
        self.language = None
        self.alternates = set()
        self.anchors = set()

    def handle_starttag(self, tag, attrs):
        attributes = dict(attrs)
        if tag == "html":
            self.language = attributes.get("lang")
        if tag == "a" and "hreflang" in attributes:
            self.alternates.add((attributes["hreflang"], attributes["href"]))
        for key, value in attrs:
            if key == "id":
                self.ids.add(value)
            if key == "href" and value.startswith("#"):
                self.anchors.add(value[1:])
            if key in ("href", "src", "srcset"):
                local_link(self.source, value)
            if key == "data-image":
                local_link(self.source, value + ".png")


pages_by_language = {}
for doc in [*ROOT.glob("*.md"), *ROOT.glob("docs/*.md"), *ROOT.glob("docs/*.html")]:
    content = doc.read_text()
    assets = Assets(doc)
    if doc.suffix == ".md":
        # GitHub renders the light/dark dashboard with inline HTML.
        for picture in re.findall(r"<picture>.*?</picture>", content, re.S):
            assets.feed(picture)
        for link in re.findall(r"\]\(([^)\s]+)\)", content):
            local_link(doc, link)
    else:
        assets.feed(content)
        if doc.name in ("index.html", "en.html"):
            pages_by_language[assets.language] = assets
        for missing in assets.anchors - assets.ids:
            errors.append(f"{doc.name}: broken anchor #{missing}")

for lang, other, link in [("ko", "en", "en.html"), ("en", "ko", "index.html")]:
    page = pages_by_language.get(lang)
    require(page and (other, link) in page.alternates, f"{lang}: missing language switch")
    require(page and {"connect", "how", "evidence", "faq", "start", "release"} <= page.ids,
            f"{lang}: missing product section")

for name in ["CHANGELOG.md", "README.md", "README.en.md", "README.ja.md", "README.zh-CN.md",
             "Packaging/START-KO.txt", "Packaging/OPEN-SOURCE.txt", "docs/manual.html",
             "docs/index.html", "docs/en.html", "docs/usage.md", "docs/verification.md"]:
    content = (ROOT / name).read_text()
    require(version in content, f"{name}: missing current version {version}")
    for filename in re.findall(r"YEOYU-([\d.]+)\.zip", content):
        require(filename == version, f"{name}: stale ZIP example {filename}")
    if name.startswith("README") or name in {"docs/usage.md", "docs/manual.html", "docs/index.html", "docs/en.html"}:
        for term in ["Codex CLI", "Review hooks", "/hooks", "PreToolUse", "Unnamed hook", "IDE"]:
            require(term in content, f"{name}: missing Codex CLI guidance for {term}")
    if name.startswith("README"):
        for term in ["Packaging/TEAM.md", "docs/update-available.png", "docs/update-ready.png", "CHANGELOG.md", "docs/disk.png", "disk --worktrees", "GitHub Pages", "./verify.sh"]:
            require(term in content, f"{name}: missing {term}")

# The project lives below a GitHub Pages subpath. Verify discovery URLs offline.
public = "https://seongbeom.github.io/yeoyu/"
repo = "https://github.com/seongbeom/yeoyu"
editions = {"ko": "manual.html", "en": "manual.en.html", "ja": "manual.ja.html", "zh-CN": "manual.zh-CN.html"}
locations = {node.text for node in ET.parse(ROOT / "docs/sitemap.xml").iterfind(".//{*}loc")}
require(locations == {public, public + "en.html", *(public + name for name in editions.values())}, "Sitemap URL mismatch")
for lang, filename in [("ko", "index.html"), ("en", "en.html")]:
    source = (ROOT / "docs" / filename).read_text()
    url = public + (filename if lang == "en" else "")
    require(f'rel="canonical" href="{url}"' in source, f"{lang}: stale canonical")
    require(f'property="og:url" content="{url}"' in source, f"{lang}: stale share link")
    image = f"flow-{lang}.png"
    require(f'property="og:image" content="{public + image}"' in source, f"{lang}: missing preview")
    require((ROOT / "docs" / image).is_file(), f"{lang}: missing share card")
    data = json.loads(re.search(r'<script type="application/ld\+json">(.*?)</script>', source, re.S)[1])
    nodes = {node["@type"]: node for node in data["@graph"]}
    page, app, code = (nodes[k] for k in ["WebPage", "SoftwareApplication", "SoftwareSourceCode"])
    require(page["inLanguage"] == lang and page["url"] == url, f"{lang}: wrong page data")
    require(page["mainEntity"] == code["targetProduct"] == {"@id": app["@id"]}, "App link mismatch")
    require(code["codeRepository"] == repo and app["isAccessibleForFree"], "Check repository and price")
    require(f'<title>{page["name"]}</title>' in source, f"{lang}: title mismatch")
    require("aggregateRating" not in app and "review" not in app, "Do not publish unverified ratings")

notice = json.loads((ROOT / "docs/update.json").read_text())
require(notice["version"] == version, "Update notice version mismatch")
require(1 <= len(notice["notes"]) <= 4, "Expected 1–4 release highlights")
for note in notice["notes"]:
    require(1 <= len(note) <= 120 and note.isprintable(), f"Invalid release highlight: {note}")

pdfs = []
for locale, page in editions.items():
    manual = (ROOT / "docs" / page).read_text()
    require(f'<html lang="{locale}">' in manual and version in manual, f"{locale}: manual version or locale")
    require('id="codex-cli"' in manual, f"{locale}: missing Codex CLI section")
    for language, filename in editions.items():
        require(f'hreflang="{language}" href="{filename}"' in manual, f"{locale}: missing {language} switch")
    pages = manual.count("<article>")
    require(pages == 10, f"{locale}: expected ten chapters")
    for n in range(1, pages + 1):
        require(f"<b>{n:02}　/　{pages:02}</b>" in manual, f"{locale}: footer {n}")
    pdf = "Yeoyu-Manual" + ("" if locale == "ko" else "-" + locale) + ".pdf"
    require("/output/pdf/" + pdf in manual, f"{locale}: missing PDF")
    pdfs.append(str(ROOT / "output/pdf" / pdf))
subprocess.run(["/usr/bin/swift", "-e", """
import PDFKit
for path in CommandLine.arguments.dropFirst(3) {
    guard let pdf = PDFDocument(url: URL(fileURLWithPath: path)),
      pdf.pageCount == Int(CommandLine.arguments[1]),
      (0..<pdf.pageCount).allSatisfy({ pdf.page(at: $0)?.string?.contains(CommandLine.arguments[2]) == true })
    else { print("PDF page count or version mismatch", path); exit(1) }
}
""", str(pages), version, *pdfs], check=True)
if errors:
    raise SystemExit("\n".join(errors))
print(f"Docs OK · {version} · 4 languages · {pages} pages each · local links")
