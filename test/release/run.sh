#!/usr/bin/env bash
#
# Tests of .github/pin-installer.sh, which builds the files attached to a release.
#
#   bash test/release/run.sh
#
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd -P)"
readonly ROOT
T="$(mktemp -d)"
readonly T
trap 'rm -rf "$T"' EXIT

passed=0
failed=0
check() {
  local name="$1"
  shift
  if "$@" >"$T/log" 2>&1; then
    passed=$((passed + 1))
    echo "ok   $name"
  else
    failed=$((failed + 1))
    echo "FAIL $name"
    sed 's/^/    /' "$T/log"
  fi
}

pin() { bash "$ROOT/.github/pin-installer.sh" "$@"; }
rejects() { ! pin "$@"; }

check "pins the installer to the tag" pin v15.10.0-1 "$T/out"
check "writes the tag into install.sh" grep -qx 'readonly INSTALLER_REF="v15.10.0-1"' "$T/out/install.sh"
check "keeps sample-crawl.sh as it is" cmp "$ROOT/sample-crawl.sh" "$T/out/sample-crawl.sh"
# Nothing else may differ, and the pinned script must still parse.
changed_lines() { [ "$(diff "$ROOT/install.sh" "$T/out/install.sh" | grep -c '^>')" = 1 ]; }
check "changes one line only" changed_lines
check "leaves a script that parses" bash -n "$T/out/install.sh"
# A download from main would mix two versions.
no_download_from_main() { [ -f "$T/out/install.sh" ] && ! grep -n 'curl .*/main/' "$T/out/install.sh" | grep -v '^[0-9]*:#'; }
check "downloads nothing from main" no_download_from_main
check "accepts a tag without a suffix" pin v15.10.0 "$T/plain"

check "rejects a branch name" rejects main "$T/bad1"
check "rejects a tag with sed characters" rejects 'v1.0.0/&' "$T/bad2"

# A renamed or removed line must stop the release instead of shipping an unpinned installer.
mkdir -p "$T/repo/.github"
cp "$ROOT/.github/pin-installer.sh" "$T/repo/.github/" 2>/dev/null
grep -v '^readonly INSTALLER_REF=' "$ROOT/install.sh" >"$T/repo/install.sh"
cp "$ROOT/sample-crawl.sh" "$T/repo/"
missing_line() { ! bash "$T/repo/.github/pin-installer.sh" v15.10.0-1 "$T/repo/out"; }
check "rejects an install.sh without the line" missing_line

echo "$passed passed, $failed failed"
[ "$failed" = 0 ]
