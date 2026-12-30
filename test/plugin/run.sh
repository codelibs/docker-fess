#!/usr/bin/env bash
#
# Tests of download_plugin in the run.sh of the snapshot images, with the download and the
# switch to the fess user stubbed.
#
#   bash test/plugin/run.sh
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

print_log() { echo "$1 $2"; }
curl() {
  local out="" url=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      -o) out="$2"; shift ;;
      *) url="$1" ;;
    esac
    shift
  done
  [[ -z "${FAIL_DOWNLOAD:-}" ]] || return 22
  case "$url" in
    */maven-metadata.xml) printf '<timestamp>20260102.030405</timestamp>\n<buildNumber>7</buildNumber>\n' >"$out" ;;
    *) echo content >"$out" ;;
  esac
}
sha1sum() { cat >/dev/null; }
# su -s /bin/sh -c '<script>' fess <path>
su() { /bin/sh -c "$4" "$6"; }

# The plugin directory holds the given files; FESS_PLUGINS names one plugin.
install_over() {
  local plugin="$1"
  shift
  plugin_dir="$T/plugin"
  temp_dir="$T/tmp"
  rm -rf "$plugin_dir" "$temp_dir"
  mkdir -p "$plugin_dir" "$temp_dir"
  local f
  for f in "$@"; do echo old >"$plugin_dir/$f"; done
  download_plugin "$plugin"
}
holds() {
  local expected actual
  expected="$(printf '%s\n' "$@" | sort)"
  actual="$(ls "$T/plugin" | sort)"
  [[ "$expected" == "$actual" ]] || { echo "expected:"; echo "$expected"; echo "actual:"; echo "$actual"; return 1; }
}

replaces_release() {
  install_over fess-ds-git:15.11.0 fess-ds-git-15.10.0.jar
  holds fess-ds-git-15.11.0.jar
}
replaces_snapshot_builds() {
  install_over fess-ds-git:15.11.0-SNAPSHOT fess-ds-git-15.11.0-20260101.000000-1.jar fess-ds-git-15.10.0.jar
  holds fess-ds-git-15.11.0-20260102.030405-7.jar
}
keeps_other_files() {
  install_over fess-webapp-mcp:15.11.0 fess-webapp-mcp-client-15.10.0.jar fess-ds-git-15.10.0.jar fess-webapp-mcp-15.10.0.jar.bak
  holds fess-webapp-mcp-15.11.0.jar fess-webapp-mcp-client-15.10.0.jar fess-ds-git-15.10.0.jar fess-webapp-mcp-15.10.0.jar.bak
}
keeps_same_version() {
  install_over fess-ds-git:15.11.0 fess-ds-git-15.11.0.jar
  holds fess-ds-git-15.11.0.jar
}
keeps_old_when_download_fails() {
  FAIL_DOWNLOAD=1 install_over fess-ds-git:15.11.0 fess-ds-git-15.10.0.jar
  holds fess-ds-git-15.10.0.jar
}

for script in "$ROOT"/fess/snapshot*/run.sh; do
  variant="$(basename "$(dirname "$script")")"
  eval "$(sed -n '/^download_plugin() {/,/^}/p' "$script")"
  for t in replaces_release replaces_snapshot_builds keeps_other_files keeps_same_version keeps_old_when_download_fails; do
    check "$variant: $t" "$t"
  done
done

echo "passed=$passed failed=$failed"
[[ $failed -eq 0 && $passed -gt 0 ]]
