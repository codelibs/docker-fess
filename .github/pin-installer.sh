#!/usr/bin/env bash
#
# Writes the installer files of the release tag $1 into the directory $2.
#
#   bash .github/pin-installer.sh v15.10.0-1 dist
#
set -euo pipefail

tag="${1:-}"
out="${2:-}"
[[ "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+(-[0-9]+)?$ ]] ||
  { echo "ERROR: not a release tag (vX.Y.Z or vX.Y.Z-N): $tag" >&2; exit 1; }
[ -n "$out" ] || { echo "ERROR: give the output directory." >&2; exit 1; }
root="$(cd "$(dirname "$0")/.." && pwd -P)"

mkdir -p "$out"
sed "s/^readonly INSTALLER_REF=\"main\"\$/readonly INSTALLER_REF=\"$tag\"/" "$root/install.sh" >"$out/install.sh"
grep -qx "readonly INSTALLER_REF=\"$tag\"" "$out/install.sh" ||
  { echo "ERROR: install.sh has no line 'readonly INSTALLER_REF=\"main\"' to replace." >&2; exit 1; }
cp "$root/sample-crawl.sh" "$out/sample-crawl.sh"
