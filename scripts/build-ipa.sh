#!/bin/zsh
set -euo pipefail

project_root="$(cd "$(dirname "$0")/.." && pwd)"
derived_data="${CUBBIE_DERIVED_DATA:-/tmp/CubbieStreamDerivedData}"
version="${VERSION:-0.1.0}"
build_number="${BUILD_NUMBER:-16}"
output_name="KyroX-v${version}-b${build_number}-unsigned.ipa"
output_ipa="${1:-$HOME/Downloads/$output_name}"
project_ipa="$project_root/$output_name"
staging_dir="$(mktemp -d)"
trap 'rm -rf "$staging_dir"' EXIT

cd "$project_root"

# Check for competing Xcode builds
if pgrep -fl xcodebuild >/dev/null 2>&1; then
  echo "error: Another xcodebuild process is running" >&2
  exit 1
fi
if pgrep -x swift-frontend >/dev/null 2>&1; then
  echo "error: Another swift-frontend process is running" >&2
  exit 1
fi

# TMDB trending needs a read-access token from the gitignored Config/Secrets.xcconfig.
# Fail before building rather than ship an IPA whose trending rows silently never load.
# The value is never printed: it is only compared and measured.
fail() { echo "error: $1" >&2; exit 1; }
secrets_file="$project_root/Config/Secrets.xcconfig"
setup_hint="Copy Config/Secrets.xcconfig.template to Config/Secrets.xcconfig and paste your TMDB read-access token (see docs/tmdb-setup.md)."
[[ -f "$secrets_file" ]] || fail "Config/Secrets.xcconfig is missing. $setup_hint"
tmdb_token="$(sed -n 's/^[[:space:]]*TMDB_READ_ACCESS_TOKEN[[:space:]]*=[[:space:]]*//p' "$secrets_file" | tail -n 1 | tr -d '[:space:]')"
[[ -n "$tmdb_token" ]] || fail "TMDB_READ_ACCESS_TOKEN is missing or empty in Config/Secrets.xcconfig. $setup_hint"
[[ "$tmdb_token" != PASTE_TMDB* ]] || fail "TMDB_READ_ACCESS_TOKEN in Config/Secrets.xcconfig is still the template placeholder. $setup_hint"
[[ "$tmdb_token" != *'//'* ]] || fail "TMDB_READ_ACCESS_TOKEN in Config/Secrets.xcconfig contains '//', which xcconfig treats as a comment. Paste the bare token only."
(( ${#tmdb_token} >= 40 )) || fail "TMDB_READ_ACCESS_TOKEN in Config/Secrets.xcconfig is too short to be a read-access token. Use the long 'API Read Access Token', not the short API key."

# Build output is filtered so the token can never appear in a log.
redact() { T="$tmdb_token" awk '{ t = ENVIRON["T"]; while ((i = index($0, t)) > 0) $0 = substr($0, 1, i - 1) "[REDACTED]" substr($0, i + length(t)); print }'; }

xcodebuild -project CubbieStreamPlayerLab.xcodeproj \
  -scheme CubbieStreamPlayerLab -configuration Release \
  -destination 'generic/platform=iOS' \
  -derivedDataPath "$derived_data" \
  -jobs 2 \
  MARKETING_VERSION="$version" \
  CURRENT_PROJECT_VERSION="$build_number" \
  CODE_SIGNING_ALLOWED=NO build 2>&1 | redact

source_app="$derived_data/Build/Products/Release-iphoneos/CubbieStreamPlayerLab.app"
test -d "$source_app"
if codesign --verify "$source_app" >/dev/null 2>&1; then
  echo 'Expected an unsigned app, but the Release product has a signature.' >&2
  exit 1
fi
built_token="$(/usr/libexec/PlistBuddy -c 'Print :TMDBReadAccessToken' "$source_app/Info.plist" 2>/dev/null || true)"
[[ "$built_token" == "$tmdb_token" ]] || fail "The built app does not contain the configured TMDB token. Check Config/Kyro.xcconfig is attached to the target."
unset built_token
mkdir -p "$staging_dir/Payload"
ditto "$source_app" "$staging_dir/Payload/KyroX.app"
test -f "$staging_dir/Payload/KyroX.app/Legal/THIRD_PARTY_NOTICES.txt"
test -d "$staging_dir/Payload/KyroX.app/Frameworks"
(cd "$staging_dir" && zip -qry "$output_name" Payload)
mkdir -p "$HOME/Downloads"
cp "$staging_dir/$output_name" "$project_ipa"
(cd "$project_root" && shasum -a 256 "$output_name" > "$output_name.sha256")
mv "$staging_dir/$output_name" "$output_ipa"

archive_contents="$(unzip -Z -1 "$output_ipa")"
grep -Fq 'Payload/KyroX.app/Info.plist' <<< "$archive_contents"
grep -Eq '^Payload/KyroX.app/Frameworks/[^/]+\.framework/' <<< "$archive_contents"
grep -Fq 'Payload/KyroX.app/Legal/THIRD_PARTY_NOTICES.txt' <<< "$archive_contents"
zip -T "$output_ipa"
echo "Verified unsigned IPA: $output_ipa"
