#!/bin/zsh
set -euo pipefail

project_root="$(cd "$(dirname "$0")/.." && pwd)"
derived_data="${CUBBIE_DERIVED_DATA:-/tmp/CubbieStreamDerivedData}"
output_ipa="$HOME/Downloads/CubbieStream.ipa"
staging_dir="$(mktemp -d)"
trap 'rm -rf "$staging_dir"' EXIT

cd "$project_root"
xcodebuild -project CubbieStreamPlayerLab.xcodeproj \
  -scheme CubbieStreamPlayerLab -configuration Release \
  -destination 'generic/platform=iOS' \
  -derivedDataPath "$derived_data" \
  CODE_SIGNING_ALLOWED=NO build

source_app="$derived_data/Build/Products/Release-iphoneos/CubbieStreamPlayerLab.app"
test -d "$source_app"
if codesign --verify "$source_app" >/dev/null 2>&1; then
  echo 'Expected an unsigned app, but the Release product has a signature.' >&2
  exit 1
fi
mkdir -p "$staging_dir/Payload"
ditto "$source_app" "$staging_dir/Payload/CubbieStream.app"
test -f "$staging_dir/Payload/CubbieStream.app/Legal/THIRD_PARTY_NOTICES.txt"
test -d "$staging_dir/Payload/CubbieStream.app/Frameworks"
(cd "$staging_dir" && zip -qry CubbieStream.ipa Payload)
mkdir -p "$HOME/Downloads"
mv "$staging_dir/CubbieStream.ipa" "$output_ipa"

archive_contents="$(unzip -Z -1 "$output_ipa")"
grep -Fq 'Payload/CubbieStream.app/Info.plist' <<< "$archive_contents"
grep -Eq '^Payload/CubbieStream.app/Frameworks/[^/]+\.framework/' <<< "$archive_contents"
grep -Fq 'Payload/CubbieStream.app/Legal/THIRD_PARTY_NOTICES.txt' <<< "$archive_contents"
echo "Verified unsigned IPA: $output_ipa"
