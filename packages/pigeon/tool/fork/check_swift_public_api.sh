#!/usr/bin/env bash
# Copyright 2013 The Flutter Authors
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.

# Checks that Swift generated with `accessLevel: 'public'` is usable from
# another module: generates fixtures/access_level_public.dart, compiles it as a
# module, then type-checks fixtures/AccessLevelConsumer.swift (no @testable)
# against that module.
#
# Set DART to override the Dart command (default: "fvm dart").
# Set FLUTTER_ROOT to the Flutter SDK holding Flutter.xcframework
# (default: ~/fvm/versions/3.50.3).
# Set SDK and SWIFTC to override the iOS simulator SDK path and the Swift
# compiler (default: found through xcrun).

set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/../.."
read -r -a dart_command <<< "${DART:-fvm dart}"

flutter_root="${FLUTTER_ROOT:-$HOME/fvm/versions/3.50.3}"
slices=("$flutter_root"/bin/cache/artifacts/engine/ios/Flutter.xcframework/ios-*-simulator)
if [[ ! -d "${slices[0]}" ]]; then
  echo "No simulator slice of Flutter.xcframework under $flutter_root." >&2
  echo "Run 'flutter precache --ios' or set FLUTTER_ROOT." >&2
  exit 66
fi
framework_dir="${slices[0]}"

sdk="${SDK:-$(xcrun --sdk iphonesimulator --show-sdk-path)}"
swiftc="${SWIFTC:-$(xcrun --find swiftc)}"

work="$(mktemp -d "${TMPDIR:-/tmp}/pigeon-public-api.XXXXXX")"
trap 'rm -rf "$work"' EXIT

fixtures=tool/fork/fixtures
module=AccessLevelFixture
generated="$work/$module.g.swift"

# One more enum than the codec has keys for, so the codec overflow path is
# exercised as well. Appended here to keep the checked-in input small.
overflow_enums=127
input="$work/access_level_public.dart"
cp "$fixtures/access_level_public.dart" "$input"
for ((i = 0; i < overflow_enums; i++)); do
  echo "enum Overflow$i { a }" >> "$input"
done

# The copy lives outside the package, where a package name cannot be deduced.
"${dart_command[@]}" run bin/pigeon.dart --input "$input" --swift_out "$generated" \
  --package_name access_level_fixture

# Without this the overflow checks below would silently prove nothing.
if ! grep -Eq '^(private |fileprivate )?struct [A-Za-z]*CodecOverflow\b' "$generated"; then
  echo "The generated file has no codec overflow struct declaration; the fixture no longer covers it." >&2
  exit 1
fi

common=(-module-cache-path "$work/module-cache" -target arm64-apple-ios13.0-simulator
  -sdk "$sdk" -F "$framework_dir")

mkdir "$work/module"
"$swiftc" "${common[@]}" -emit-module -parse-as-library -module-name "$module" \
  -emit-module-path "$work/module/$module.swiftmodule" \
  "$generated" "$fixtures/FixtureNative.swift"
"$swiftc" "${common[@]}" -typecheck -I "$work/module" "$fixtures/AccessLevelConsumer.swift"

echo "Public API check passed."
