#!/bin/zsh
set -euo pipefail

# Unsigned IPA for Feather with ARTWORK_DIAGNOSTICS enabled.
# Ordinary Release builds remain free of this instrumentation.

project_root="$(cd "$(dirname "$0")/.." && pwd)"
derived_data="${CUBBIE_DERIVED_DATA:-/tmp/CubbieStreamDerivedDataDiag}"
output_ipa="${CUBBIE_DIAG_IPA:-$HOME/Downloads/Kyro-Artwork-Diagnostics.ipa}"
staging_dir="$(mktemp -d)"
trap 'rm -rf "$staging_dir"' EXIT

cd "$project_root"
xcodebuild -project CubbieStreamPlayerLab.xcodeproj \
  -scheme CubbieStreamPlayerLab -configuration Release \
  -destination 'generic/platform=iOS' \
  -derivedDataPath "$derived_data" \
  CODE_SIGNING_ALLOWED=NO \
  OTHER_SWIFT_FLAGS='$(inherited) -DARTWORK_DIAGNOSTICS' \
  build

source_app="$derived_data/Build/Products/Release-iphoneos/CubbieStreamPlayerLab.app"
test -d "$source_app"
if codesign --verify "$source_app" >/dev/null 2>&1; then
  echo 'Expected an unsigned app, but the diagnostic product has a signature.' >&2
  exit 1
fi

# Confirm ARTWORK_DIAGNOSTICS compiled into this product. Capture strings
# before grep so a match cannot SIGPIPE `strings` under `pipefail`.
# `paint-appear` is a short Swift string and may not be a C string in the
# binary; the longer cache-evict prefix is the scroll-flash marker.
diagnostic_strings="$(strings "$source_app/CubbieStreamPlayerLab")"
if ! grep -Fq 'build=artwork-diagnostics' <<<"$diagnostic_strings"; then
  echo 'Diagnostic IPA is missing artwork-diagnostics instrumentation.' >&2
  exit 1
fi
if ! grep -Fq 'cache-evict asset=' <<<"$diagnostic_strings"; then
  echo 'Diagnostic IPA is missing scroll-flash cache eviction instrumentation.' >&2
  exit 1
fi
# "networkLoad" is a short Swift string and is not a C string in the binary.
# The diagnostics-only metrics type is the durable marker.
if ! grep -Fq 'ArtworkFetchMetrics' <<<"$diagnostic_strings"; then
  echo 'Diagnostic IPA is missing URLCache fetch instrumentation.' >&2
  exit 1
fi
if ! grep -Fq 'Artwork Diagnostics' <<<"$diagnostic_strings"; then
  echo 'Diagnostic IPA is missing Artwork Diagnostics UI strings.' >&2
  exit 1
fi

# Distinguish the Feather install from ordinary Kyro Release builds.
/usr/libexec/PlistBuddy -c "Set :CFBundleDisplayName Kyro Diag" "$source_app/Info.plist"

mkdir -p "$staging_dir/Payload"
ditto "$source_app" "$staging_dir/Payload/CubbieStream.app"
test -f "$staging_dir/Payload/CubbieStream.app/Legal/THIRD_PARTY_NOTICES.txt"
test -d "$staging_dir/Payload/CubbieStream.app/Frameworks"
(cd "$staging_dir" && zip -qry CubbieStream.ipa Payload)
mkdir -p "$(dirname "$output_ipa")"
mv "$staging_dir/CubbieStream.ipa" "$output_ipa"

archive_contents="$(unzip -Z -1 "$output_ipa")"
grep -Fq 'Payload/CubbieStream.app/Info.plist' <<< "$archive_contents"
grep -Eq '^Payload/CubbieStream.app/Frameworks/[^/]+\.framework/' <<< "$archive_contents"
grep -Fq 'Payload/CubbieStream.app/Legal/THIRD_PARTY_NOTICES.txt' <<< "$archive_contents"
echo "Verified unsigned diagnostic IPA: $output_ipa"
