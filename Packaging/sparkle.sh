#!/bin/zsh
# Pinned upstream release. Cache outside the signed app, verify on every build.
set -euo pipefail
cd "${0:A:h}/.."
version=2.11.0
digest=34940e60a4f8a0b1c3bcbb8a6ecc15a0708b55d0b667e9a3bfc732df354bb89e
cache="${YEOYU_SPARKLE_CACHE:-$PWD/.build/sparkle}"
mkdir -p "$cache"
archive="$cache/Sparkle-$version.tar.xz"
if [[ ! -f "$archive" ]]; then
  temp=$(mktemp "$cache/download.XXXXXXXX")
  trap 'rm -f "$temp"' EXIT
  curl -fsSL --proto '=https' --proto-redir '=https' --max-time 120 --retry 2 \
    "https://github.com/sparkle-project/Sparkle/releases/download/$version/Sparkle-$version.tar.xz" -o "$temp"
  [[ "$(shasum -a 256 < "$temp" | cut -d' ' -f1)" == "$digest" ]]
  mv "$temp" "$archive"
fi
[[ "$(shasum -a 256 < "$archive" | cut -d' ' -f1)" == "$digest" ]] || { echo 'Invalid Sparkle checksum' >&2; exit 1; }
mkdir -p "$1"
tar -xf "$archive" -C "$1" Sparkle.framework LICENSE bin/sign_update bin/generate_keys
codesign --verify --deep --strict "$1/Sparkle.framework"
diff -b Packaging/Sparkle-LICENSE.txt "$1/LICENSE"
