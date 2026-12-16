"""Check published Sparkle metadata offline with the app's public key only."""
import argparse
from base64 import b64decode
from pathlib import Path
import plistlib
import re
import subprocess
import xml.etree.ElementTree as ET

parser = argparse.ArgumentParser()
parser.add_argument("--feed", type=Path, default=Path("docs/appcast.xml"))
parser.add_argument("--archive", type=Path, help="also verify the current release ZIP for Sparkle")
args = parser.parse_args()
info = plistlib.loads(Path("Info.plist").read_bytes())
feed = args.feed.read_bytes()
marker = re.search(rb"<!-- sparkle-signatures:\nedSignature: ([\w+/=]+)\nlength: (\d+)\n-->\s*\Z", feed)
if not marker or int(marker[2]) != marker.start():
    raise SystemExit("Invalid feed signature block or byte count")

verify = """
import Foundation
import CryptoKit
let data = FileHandle.standardInput.readDataToEndOfFile()
let key = try Curve25519.Signing.PublicKey(rawRepresentation: data.prefix(32))
guard key.isValidSignature(data[32..<96], for: data.dropFirst(96)) else {
  exit(1)
}
"""


def check(data, signature):
    key = b64decode(info["SUPublicEDKey"], validate=True)
    sig = b64decode(signature, validate=True)
    if len(key) != 32 or len(sig) != 64:
        raise SystemExit("Invalid key or signature length")
    result = subprocess.run(["xcrun", "swift", "-e", verify], input=key + sig + data)
    if result.returncode:
        raise SystemExit("Ed25519 signature verification failed")


check(feed[:marker.start()], marker[1].decode())
sparkle = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"
channel = ET.fromstring(feed).find("channel")
if channel.findtext(sparkle + "bundleIdentifier") != info["CFBundleIdentifier"]:
    raise SystemExit("Incorrect feed bundle identifier")
if args.archive:
    item = channel.find("item")
    version = info["CFBundleShortVersionString"]
    archive = args.archive.read_bytes()
    enclosure = item.find("enclosure")
    url = f"https://github.com/seongbeom/yeoyu/releases/download/v{version}/YEOYU-{version}-update.zip"
    if (item.findtext(sparkle + "version") != info["CFBundleVersion"]
            or item.findtext(sparkle + "shortVersionString") != version
            or item.findtext(sparkle + "minimumSystemVersion") != info["LSMinimumSystemVersion"]
            or enclosure.get("url") != url or int(enclosure.get("length")) != len(archive)):
        raise SystemExit("Update metadata mismatch")
    check(archive, enclosure.attrib[sparkle + "edSignature"])
print("Ed25519 OK ·", args.feed, args.archive or "")
