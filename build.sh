#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"
umask 022
export TZ=UTC LC_ALL=C COPYFILE_DISABLE=1
mkdir -p dist
stage=$(mktemp -d "$PWD/dist/.package.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
folder="Yeoyu"
version=$(plutil -extract CFBundleShortVersionString raw -o - Info.plist)
archive="YEOYU-$version.zip"
app="$stage/$folder/$folder.app"
binary="$app/Contents/MacOS/orm"
mkdir -p "$app/Contents/"{MacOS,Resources} "$stage/AppIcon.iconset"
./Packaging/sparkle.sh "$stage/deps"
mkdir -p "$app/Contents/Frameworks"
cp -R "$stage/deps/Sparkle.framework" "$app/Contents/Frameworks/"
install -m 644 Packaging/Sparkle-LICENSE.txt "$app/Contents/Resources/"
plutil -lint Info.plist
install -m 644 Info.plist "$app/Contents/Info.plist"
# Finder localizes the display name separately from the existing Yeoyu.app path.
plutil -lint Packaging/InfoPlist.strings
for localeName in en ko; do
  mkdir -p "$app/Contents/Resources/$localeName.lproj"
  install -m 644 Packaging/InfoPlist.strings "$app/Contents/Resources/$localeName.lproj/"
done
install -m 644 output/pdf/Yeoyu-Manual.pdf "$app/Contents/Resources/"
ln -s "$folder.app/Contents/Resources/Yeoyu-Manual.pdf" "$stage/$folder/Yeoyu-Manual.pdf"
install -m 644 LICENSE Packaging/{OPEN-SOURCE,START-KO}.txt "$stage/$folder/"
xcrun swiftc -parse-as-library Packaging/Icon.swift -o "$stage/draw-icon"
"$stage/draw-icon" "$stage/AppIcon.iconset"
iconutil -c icns "$stage/AppIcon.iconset" -o "$app/Contents/Resources/AppIcon.icns"
for cpu in arm64 x86_64; do
  flags=(-c release -j "${YEOYU_BUILD_JOBS:-2}" --triple "${cpu}-apple-macosx13.0" -debug-info-format none
    -Xswiftc "-F$stage/deps" -Xlinker "-F$stage/deps"
    -Xlinker -rpath -Xlinker '@executable_path/../Frameworks'
    -Xswiftc -warnings-as-errors -Xswiftc -file-prefix-map -Xswiftc "$PWD=." -Xcc "-ffile-prefix-map=$PWD=.")
  swift build "${flags[@]}"
  bin=$(swift build "${flags[@]}" --show-bin-path)
  install -m 755 "$bin/orm" "$stage/$cpu"
  strip -S -x "$stage/$cpu"
done
lipo -create "$stage/arm64" "$stage/x86_64" -output "$binary"
lipo "$binary" -verify_arch arm64 x86_64
codesign --force --sign - --timestamp=none "$app"
codesign --verify --deep --strict --all-architectures "$app"
for commandName in yeoyu orm; do
  ln -s "$folder.app/Contents/MacOS/orm" "$stage/$folder/$commandName"
done
(
  cd "$stage"
  if grep -aErq '/Users/|/private/var/folders/|(^|[^m])/Volumes/|orca_session_id:[0-9a-fA-F]{8}-|ledger-v1.json"[[:space:]]*:' "$folder"; then
    echo "Unexpected private path or session data in payload" >&2
    exit 1
  fi
  find "$folder" -exec touch -h -t 202401010000 {} +
  find "$folder" | sort | zip -X -q -y "$archive" -@
  shasum -a 256 "$archive" > "$archive.sha256"
  shasum -a 256 -c "$archive.sha256"
)
# Only replace generated team output. Leave any running legacy build intact.
if [[ -e "dist/$folder" ]]; then
  mv "dist/$folder" "$stage/previous"
fi
mv "$stage/$folder" "$stage/$archive" "$stage/$archive.sha256" dist/
# Preserve an existing legacy development app or CLI.
if [[ ! -e dist/orm && ! -L dist/orm ]]; then
  ln -s "$folder/orm" dist/orm
fi
cat "dist/$archive.sha256"
