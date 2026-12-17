#!/bin/zsh
# One entry point shared by contributors and CI. No publishing or installation.
set -euo pipefail
cd "${0:A:h}"
if (( $# > 1 )) || [[ "${1:-}" != "" && $1 != --release ]]; then
  echo 'Usage: ./verify.sh [--release]' >&2
  exit 2
fi
# The Darwin restoration probe must start at the default priority.
if [[ "${1:-}" == --release ]] && (( $(/bin/ps -o nice= -p $$) != 0 )); then
  echo 'Run ./verify.sh --release at default priority. Use YEOYU_BUILD_JOBS=1 to limit compiler load.' >&2
  exit 64
fi
unset PYTHONOPTIMIZE
git diff --check
git diff --cached --check
xcrun swift-format lint --recursive --strict Sources/orm Tests/ManagerTests Packaging/Icon.swift
mkdir -p .integration
YEOYU_TEST_SCREENSHOTS="$PWD/.integration" swift test -j "${YEOYU_BUILD_JOBS:-2}" -Xswiftc -warnings-as-errors
python3 Tests/selective.py --debug
python3 Tests/user_guard.py --debug
python3 Tests/connection_paths.py
python3 Tests/claude_upgrade.py --debug
python3 -IB Tests/field_watch.py
python3 Tests/docs.py
python3 Tests/verify_feed.py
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
cp output/pdf/Yeoyu-Manual{,-en,-ja,-zh-CN}.pdf "$stage/output/pdf/"
(
  export YEOYU_SPARKLE_CACHE="$PWD/.build/sparkle"
  cd "$stage"
  ./build.sh
  cp "dist/$zipname" first.zip
  ./build.sh
  cmp first.zip "dist/$zipname"
  python3 Tests/builds.py
  python3 Tests/agents.py
  python3 Tests/protection.py
  python3 Tests/user_guard.py
  python3 Tests/shell_admission.py
  python3 Tests/launch_budget.py
  python3 Tests/effect.py
  python3 Tests/integration.py
  python3 Tests/distribution.py
  ./Packaging/sparkle.sh .integration/test-dep
  python3 Tests/update_install.py .integration/test-dep
)
mkdir -p dist
cp "$stage/dist/$zipname"{,.sha256} dist/
(cd dist && shasum -a 256 -c "$zipname.sha256")
