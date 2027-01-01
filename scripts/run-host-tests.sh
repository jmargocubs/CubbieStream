#!/usr/bin/env bash
# Runs Kyro X's standalone host test programs (Tests/*.swift, each with @main) on this Mac.
# Each test is compiled together with the app's logic sources for Mac Catalyst
# (arm64-apple-ios18.0-macabi), which provides UIKit and runs natively, so no iOS Simulator
# is needed. Files that import the AetherEngine package are excluded; tests that need them
# cannot run here and are covered by the Xcode compile check instead.
#
# Usage: scripts/run-host-tests.sh [TestName ...]   (default: every test in Tests/)
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
out="${KYROX_HOST_TEST_DIR:-$(mktemp -d)}"
sdk="$(xcrun --sdk macosx --show-sdk-path)"
target="arm64-apple-ios18.0-macabi"

ios_support="$sdk/System/iOSSupport"
catalyst=(-target "$target" -sdk "$sdk"
  -Fsystem "$ios_support/System/Library/Frameworks"
  -I "$ios_support/usr/lib/swift" -L "$ios_support/usr/lib/swift")

core=(CubbieStreamPlayerLab/Domain/*.swift CubbieStreamPlayerLab/Services/*.swift CubbieStreamPlayerLab/App/KyroTheme.swift CubbieStreamPlayerLab/App/HayReelUI/HayReelTokens.swift)
for file in CubbieStreamPlayerLab/PlayerEngine/*.swift; do
  case "$(basename "$file")" in
    StreamPlaybackEngine.swift|PictureInPictureManager.swift|PlaybackCoordinator.swift|\
    PlaybackEngineRegistry.swift|AVPlayerEngine.swift) ;;
    *) core+=("$file") ;;
  esac
done

if [[ $# -gt 0 ]]; then
  tests=("$@")
else
  tests=()
  for file in Tests/*.swift; do tests+=("$(basename "$file" .swift)"); done
fi

passed=(); failed=(); uncompilable=(); skipped=()
shared="$out/host-core"
core_snap="$out/core-src"
mkdir -p "$shared" "$core_snap"
snap_core=()
for file in "${core[@]}"; do
  dir="$core_snap/$(dirname "$file")"
  mkdir -p "$dir"
  cp "$file" "$core_snap/$file"
  snap_core+=("$core_snap/$file")
done
if ! xcrun swiftc "${catalyst[@]}" -j 2 -whole-module-optimization -suppress-warnings \
    -parse-as-library -enable-testing -module-name KyroHostCore \
    -emit-module -emit-module-path "$shared/KyroHostCore.swiftmodule" \
    -emit-library -static -o "$shared/libKyroHostCore.a" "${snap_core[@]}" >"$shared/build.log" 2>&1; then
  echo "COMPILE-FAIL host core ($shared/build.log)"; exit 1
fi
for name in "${tests[@]}"; do
  # This test instantiates AetherEngine, which is unavailable on Mac Catalyst.
  if [[ "$name" == PlaybackEngineRegistryTests ]]; then
    skipped+=("$name"); echo "SKIP $name (requires the iOS AetherEngine binary)"; continue
  fi
  log="$out/$name.log"
  # A test may name extra app files with lines like: // host-test-extra: CubbieStreamPlayerLab/App/X.swift
  extra=()
  while IFS= read -r path; do [[ -n "$path" ]] && extra+=("$path"); done < <(
    sed -n 's|^// host-test-extra: *||p' "Tests/$name.swift")
  # ...and compilation conditions with lines like: // host-test-define: ARTWORK_DIAGNOSTICS
  defines=()
  while IFS= read -r flag; do [[ -n "$flag" ]] && defines+=("-D$flag"); done < <(
    sed -n 's|^// host-test-define: *\([A-Za-z_][A-Za-z0-9_]*\) *$|\1|p' "Tests/$name.swift")
  if [[ ${#defines[@]} -gt 0 ]]; then
    inputs=("${snap_core[@]}")
  else
    inputs=(-I "$shared" -L "$shared" -lKyroHostCore -Xfrontend -testable-import-module -Xfrontend KyroHostCore)
  fi
  if ! xcrun swiftc -parse-as-library "${catalyst[@]}" -j 2 -suppress-warnings ${defines[@]+"${defines[@]}"} \
      -o "$out/$name" "Tests/$name.swift" "${inputs[@]}" ${extra[@]+"${extra[@]}"} >"$log" 2>&1; then
    uncompilable+=("$name"); echo "COMPILE-FAIL $name ($log)"; continue
  fi
  if "$out/$name" >>"$log" 2>&1; then
    passed+=("$name"); echo "PASS $name"
  else
    failed+=("$name"); echo "FAIL $name ($log)"
  fi
done

echo
echo "passed: ${#passed[@]}  failed: ${#failed[@]}  compile failures: ${#uncompilable[@]}  skipped: ${#skipped[@]}"
[[ ${#failed[@]} -eq 0 && ${#uncompilable[@]} -eq 0 ]]
