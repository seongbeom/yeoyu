#!/bin/zsh
# Optional refresh of the committed manual. Regular builds use the reviewed PDF.
set -euo pipefail
cd "${0:A:h}/.."
mkdir -p output/pdf .integration
profile=$(mktemp -d "$PWD/.integration/print.XXXXXXXX")
trap 'rm -rf "$profile"' EXIT
"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" \
  --headless --disable-gpu --user-data-dir="$profile" --no-first-run --no-default-browser-check \
  --disable-background-networking --disable-sync --disable-extensions \
  --host-resolver-rules='MAP * ~NOTFOUND' --no-pdf-header-footer \
  --print-to-pdf="$profile/manual.pdf" "file://$PWD/docs/manual.html"
install -m 644 "$profile/manual.pdf" output/pdf/Yeoyu-Manual.pdf
shasum -a 256 docs/manual.html docs/menu.png output/pdf/Yeoyu-Manual.pdf > Packaging/manual.sha256
