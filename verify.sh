#!/bin/zsh
# One entry point shared by contributors and CI. No publishing or installation.
set -euo pipefail
cd "${0:A:h}"
if (( $# > 1 )) || [[ "${1:-}" != "" && $1 != --release ]]; then
  echo 'Usage: ./verify.sh [--release]' >&2
  exit 2
fi
unset PYTHONOPTIMIZE
git diff --check
git diff --cached --check
xcrun swift-format lint --recursive --strict Sources/orm Tests/ManagerTests Packaging/Icon.swift
swift test -j 2 -Xswiftc -warnings-as-errors
python3 Tests/docs.py
shasum -a 256 -c Packaging/manual.sha256
[[ "${1:-}" == --release ]] || exit 0

# Build from an allowlist in a clean temporary tree. Never move the user's
# running app or leave test ledgers and disposable homes in the source tree.
mkdir -p .integration
stage=$(mktemp -d "$PWD/.integration/yeoyu-release.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
version=$(plutil -extract CFBundleShortVersionString raw -o - Info.plist)
zipname="YEOYU-$version.zip"
mkdir -p "$stage/output/pdf"
cp -R Package.swift Info.plist LICENSE Sources Tests Packaging build.sh "$stage/"
cp output/pdf/Yeoyu-Manual.pdf "$stage/output/pdf/"
(
  cd "$stage"
  ./build.sh
  cp "dist/$zipname" first.zip
  ./build.sh
  cmp first.zip "dist/$zipname"
  python3 Tests/builds.py
  python3 Tests/agents.py
  python3 Tests/integration.py
  python3 Tests/distribution.py
)
mkdir -p dist
cp "$stage/dist/$zipname"{,.sha256} dist/
(cd dist && shasum -a 256 -c "$zipname.sha256")
