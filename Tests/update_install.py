"""Exercise Sparkle on a disposable app with its own identifier and signing key."""
import base64
import functools
import http.server
from pathlib import Path
import plistlib
import shutil
import subprocess as sp
import sys
import tempfile
import threading
import time
import uuid

root = Path(__file__).resolve().parents[1]
deps = Path(sys.argv[1]).resolve()
identifier = "local.yeoyu.update-test." + uuid.uuid4().hex
keypair = sp.check_output(["swift", "-e", """
import CryptoKit
import Foundation
let k = Curve25519.Signing.PrivateKey()
print(k.rawRepresentation.base64EncodedString(), k.publicKey.rawRepresentation.base64EncodedString())
"""]).split()
secret, public = keypair
assert len(base64.b64decode(public)) == 32


def sign(*args):
    return sp.check_output([deps / "bin/sign_update", "-f", "-", "-p", *args],
                           input=secret + b"\n").decode().strip()


with tempfile.TemporaryDirectory(dir=root / ".integration") as temp:
    work = Path(temp)
    web = work / "web"
    web.mkdir()
    server = http.server.ThreadingHTTPServer(
        ("127.0.0.1", 0), functools.partial(http.server.SimpleHTTPRequestHandler, directory=web))
    endpoint = f"http://127.0.0.1:{server.server_port}"
    app = work / "Fixture.app"
    contents = app / "Contents"
    (contents / "MacOS").mkdir(parents=True)
    shutil.copytree(deps / "Sparkle.framework", contents / "Frameworks/Sparkle.framework", symlinks=True)
    sp.run(["swiftc", "-parse-as-library", "-F", deps, "-Xlinker", "-rpath",
            "-Xlinker", "@executable_path/../Frameworks",
            root / "Sources/orm/SignedUpdates.swift", root / "Tests/UpdateHost.swift",
            "-o", contents / "MacOS/Fixture"], check=True)
    info = plistlib.loads((root / "Info.plist").read_bytes())
    info.update(CFBundleName="Fixture", CFBundleDisplayName="Fixture", CFBundleExecutable="Fixture",
                CFBundleIdentifier=identifier, SUFeedURL=endpoint + "/appcast.xml",
                SUPublicEDKey=public.decode(), SUEnableAutomaticChecks=True, SUAutomaticallyUpdate=True)
    for version in ("2", "1"):
        info.update(CFBundleVersion=version, CFBundleShortVersionString=version + ".0.0")
        (contents / "Info.plist").write_bytes(plistlib.dumps(info))
        sp.run(["codesign", "--force", "--sign", "-", app], check=True)
        if version == "2":
            package = web / "update.zip"
            sp.run(["ditto", "-c", "-k", "--keepParent", app, package], check=True)
    feed = web / "appcast.xml"
    feed.write_text(f"""<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
<channel><title>Update fixture</title><sparkle:bundleIdentifier>{identifier}</sparkle:bundleIdentifier>
<item><title>2</title><sparkle:version>2</sparkle:version><sparkle:shortVersionString>2.0.0</sparkle:shortVersionString>
<enclosure url="{endpoint}/update.zip" length="{package.stat().st_size}" type="application/octet-stream" sparkle:edSignature="{sign(package)}" />
</item></channel></rss>
""")
    sign(feed)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    start = time.monotonic()
    try:
        proc = sp.Popen([contents / "MacOS/Fixture"])
        while not (work / "reopened").exists() and time.monotonic() - start < 66:
            time.sleep(0.5)
        assert (work / "reopened").exists(), "automatic installation or relaunch failed"
        assert time.monotonic() - start >= 16, "job hold or idle period lost"
        assert proc.wait(timeout=10) == 0
        assert plistlib.loads((contents / "Info.plist").read_bytes())["CFBundleVersion"] == "2"
        sp.run(["codesign", "--verify", "--deep", "--strict", app], check=True)
        print("Signed feed → download → job hold → automatic installation → relaunch OK")
    finally:
        server.shutdown()
        server.server_close()
