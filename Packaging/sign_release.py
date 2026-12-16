"""Local release maintainer step. Uses the macOS Keychain, never exports a key."""
from hashlib import sha256
import json
from pathlib import Path
import plistlib
import shutil
import subprocess as sp
import tempfile
import xml.etree.ElementTree as ET
import zipfile

root = Path(__file__).resolve().parents[1]
dist = root / "dist"
info = plistlib.loads((root / "Info.plist").read_bytes())
version = info["CFBundleShortVersionString"]
notes = json.loads((root / "docs/update.json").read_text())
archive = dist / f"YEOYU-{version}.zip"
account = "local.yeoyu.monitor.sparkle.ed25519"
if notes["version"] != version:
    raise SystemExit("Version mismatch")
if sha256(archive.read_bytes()).hexdigest() != Path(str(archive) + ".sha256").read_text().split()[0]:
    raise SystemExit("Archive checksum mismatch")
with tempfile.TemporaryDirectory(dir=dist) as tmp:
    work = Path(tmp)
    sp.run([root / "Packaging/sparkle.sh", work], check=True)
    signer = [work / "bin/sign_update", "--account", account]
    public = sp.check_output([work / "bin/generate_keys", "--account", account, "-p"], text=True).strip()
    if public != info["SUPublicEDKey"]:
        raise SystemExit("Wrong signing identity")
    bundle = "Yeoyu/Yeoyu.app/"
    update = work / f"YEOYU-{version}-update.zip"
    with zipfile.ZipFile(archive) as source, zipfile.ZipFile(update, "w") as target:
        if plistlib.loads(source.read(bundle + "Contents/Info.plist")) != info:
            raise SystemExit("Bundle metadata mismatch")
        for entry in source.infolist():
            if entry.filename.startswith(bundle):
                payload = source.read(entry)
                entry.filename = entry.filename[len("Yeoyu/"):]
                target.writestr(entry, payload)
    sp.run(["ditto", "-x", "-k", update, work], check=True)
    sp.run(["codesign", "--verify", "--strict", "--deep", "--all-architectures",
            work / "Yeoyu.app"], check=True)
    sig = sp.check_output([*signer, "-p", update], text=True).strip()
    sp.run([*signer, "--verify", update, sig], check=True)
    rss = ET.Element("rss", version="2.0",
                     attrib={"xmlns:sparkle": "http://www.andymatuschak.org/xml-namespaces/sparkle"})
    channel = ET.SubElement(rss, "channel")
    ET.SubElement(channel, "title").text = "YEOYU"
    ET.SubElement(channel, "sparkle:bundleIdentifier").text = info["CFBundleIdentifier"]
    item = ET.SubElement(channel, "item")
    ET.SubElement(item, "title").text = "YEOYU " + version
    ET.SubElement(item, "sparkle:version").text = info["CFBundleVersion"]
    ET.SubElement(item, "sparkle:shortVersionString").text = version
    ET.SubElement(item, "sparkle:minimumSystemVersion").text = info["LSMinimumSystemVersion"]
    ET.SubElement(item, "description", {"sparkle:format": "plain-text"}).text = "\n\n".join(notes["notes"])
    ET.SubElement(item, "enclosure", {
        "url": f"https://github.com/seongbeom/yeoyu/releases/download/v{version}/{update.name}",
        "length": str(update.stat().st_size), "type": "application/octet-stream",
        "sparkle:edSignature": sig})
    feed = work / "appcast.xml"
    ET.indent(rss)
    ET.ElementTree(rss).write(feed, encoding="utf-8", xml_declaration=True)
    sp.run([*signer, feed], check=True)
    sp.run([*signer, "--verify", feed], check=True)
    checksum = sha256(update.read_bytes()).hexdigest()
    (dist / (update.name + ".sha256")).write_text(f"{checksum}  {update.name}\n")
    shutil.copyfile(update, dist / update.name)
    shutil.copyfile(feed, root / "docs/appcast.xml")
    print("Signed and verified", update.name, checksum)
