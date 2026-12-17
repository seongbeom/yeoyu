#!/bin/zsh
# Regenerate each reviewed edition separately, with no network or shared profile.
set -euo pipefail
cd "${0:A:h}/.."
mkdir -p output/pdf .integration
profile=$(mktemp -d "$PWD/.integration/print.XXXXXXXX")
trap 'rm -rf "$profile"' EXIT
sources=(docs/menu.png)
for locale in ko en ja zh-CN; do
  html="docs/manual.$locale.html"
  pdf="output/pdf/Yeoyu-Manual-$locale.pdf"
  if [[ $locale == ko ]]; then
    html=docs/manual.html
    pdf=output/pdf/Yeoyu-Manual.pdf
  fi
  "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" \
    --headless --disable-gpu --user-data-dir="$profile/$locale" --no-first-run --no-default-browser-check \
    --disable-background-networking --disable-sync --disable-extensions \
    --host-resolver-rules='MAP * ~NOTFOUND' --no-pdf-header-footer \
    --print-to-pdf="$profile/$locale.pdf" "file://$PWD/$html"
  sources+=("$html" "$pdf")
done
for locale in ko en ja zh-CN; do
  pdf="output/pdf/Yeoyu-Manual-$locale.pdf"
  if [[ $locale == ko ]]; then pdf=output/pdf/Yeoyu-Manual.pdf; fi
  install -m 644 "$profile/$locale.pdf" "$pdf"
done
shasum -a 256 "${sources[@]}" > Packaging/manual.sha256
