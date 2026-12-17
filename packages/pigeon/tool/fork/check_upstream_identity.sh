#!/usr/bin/env bash
# Copyright 2013 The Flutter Authors
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.

# Checks that, with no accessLevel set, the generated Swift is identical to
# upstream's: runs gen_swift_all.sh into a fresh temporary directory and diffs
# it against a baseline directory.
#
# Usage: check_upstream_identity.sh [baseline_dir]
#
# The baseline defaults to $BASELINE_DIR, then "$TMPDIR/pigeon-baseline". Create
# it by running gen_swift_all.sh, with an empty output directory, on a pristine
# checkout of the upstream version this fork is based on.
#
# Set DART to override the Dart command (default: "fvm dart").

set -euo pipefail

tmp_root="${TMPDIR:-/tmp}"
baseline="${1:-${BASELINE_DIR:-$tmp_root/pigeon-baseline}}"
if [[ ! -d "$baseline" || ! -f "$baseline/SKIPPED.txt" ]] \
    || ! compgen -G "$baseline/*.g.swift" > /dev/null; then
  echo "Baseline directory missing or not gen_swift_all.sh output: $baseline" >&2
  echo "Run gen_swift_all.sh <empty_dir> on a pristine upstream checkout and pass" >&2
  echo "that directory as an argument or in BASELINE_DIR." >&2
  exit 66
fi

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
work="$(mktemp -d "$tmp_root/pigeon-fork.XXXXXX")"
trap 'rm -rf "$work"' EXIT

# One input prints non-Swift output to stdout, so keep the log for failures only.
if ! bash "$script_dir/gen_swift_all.sh" "$work/out" > "$work/gen.log" 2>&1; then
  cat "$work/gen.log" >&2
  exit 1
fi
tail -n 3 "$work/gen.log"

if ! diff -r "$baseline" "$work/out"; then
  echo "Generated Swift differs from the upstream baseline." >&2
  exit 1
fi
echo "Generated Swift is identical to the upstream baseline."
