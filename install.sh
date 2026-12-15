#!/usr/bin/env bash
#
# Quick installer for Fess with Docker Compose.
#
# Downloads the two Compose files of a released docker-fess tag (never "main" or "latest"),
# starts Fess and OpenSearch, and waits until the Fess health endpoint answers.
#
# Read it before you run it:
#   curl -fsSLO https://raw.githubusercontent.com/codelibs/docker-fess/main/install.sh
#   less install.sh
#   bash install.sh
#
# The script never uses sudo and never changes a kernel setting: on Linux it only reads
# vm.max_map_count and tells you the command to run when the value is too low.
#
# Environment overrides:
#   FESS_VERSION          Released version, N.N.N, 15.9.0 or later (default: 15.10.0); earlier versions
#                         have not been tried with this script. The Compose files come from the
#                         docker-fess tag vN.N.N and name the matching Fess and OpenSearch images.
#   FESS_HTTP_PORT        Host port for Fess (default: 8080).
#   FESS_PROJECT_NAME     Compose project name (default: fess). Any other name also prefixes the
#                         container names (<name>-fess01, <name>-search01) so that stacks can coexist.
#   FESS_OPENSEARCH_PORT  Publish OpenSearch on 127.0.0.1:<port>. Not published by default, because
#                         the OpenSearch of this stack has its security plugin disabled.
#   FESS_WAIT_TIMEOUT     Seconds to wait for Fess after the containers start (default: 300).
#
set -euo pipefail

# Bump this with the image tags in compose/compose.yaml when a docker-fess release tag is cut.
# The tag vN.N.N has to exist, because the Compose files are downloaded from it.
readonly DEFAULT_VERSION="15.10.0"
# Versions before this one have not been tried with this script.
readonly MIN_VERSION="15.9.0"
readonly DEFAULT_PROJECT="fess"
readonly REPO_RAW="https://raw.githubusercontent.com/codelibs/docker-fess"
readonly MIN_MAP_COUNT=262144
# "!override" and "!reset" in the generated override file need Compose 2.24.4 or later.
readonly MIN_COMPOSE="2.24.4"

usage() {
  cat <<EOF
Usage: bash install.sh [--dir DIR] [--force]

Installs Fess and OpenSearch with Docker Compose into DIR (default: ./fess-docker).

  --dir DIR   Directory to create for the Compose files (default: fess-docker)
  --force     Use DIR although it exists, but only if it is empty or holds a previous install
              of this script (it has a compose-install.yaml). The files in it are overwritten
              and the check for a busy port is skipped
  -h, --help  Show this help

Environment overrides: FESS_VERSION, FESS_HTTP_PORT, FESS_PROJECT_NAME, FESS_OPENSEARCH_PORT,
FESS_WAIT_TIMEOUT. See the comments at the top of this file.
EOF
}

info() { printf '==> %s\n' "$*"; }
note() { printf '    %s\n' "$*"; }
die() {
  printf 'ERROR: %s\n' "$*" >&2
  exit 1
}

# Succeeds when $1 >= $2, both dotted numeric versions.
version_ge() {
  local IFS=. i x y
  local -a a b
  read -r -a a <<<"${1#v}"
  read -r -a b <<<"${2#v}"
  for i in 0 1 2; do
    # Keep only the leading digits of each part: "1-desktop" and "1+ds1-0ubuntu1~24" both mean 1.
    x="${a[i]:-0}"
    y="${b[i]:-0}"
    x="${x%%[!0-9]*}"
    y="${y%%[!0-9]*}"
    x="$((10#${x:-0}))"
    y="$((10#${y:-0}))"
    if ((x > y)); then return 0; fi
    if ((x < y)); then return 1; fi
  done
  return 0
}

# Succeeds when $1 is a TCP port number.
valid_port() {
  [[ "$1" =~ ^[0-9]+$ ]] && (($1 >= 1 && $1 <= 65535))
}

# Succeeds when something already listens on 127.0.0.1:$1.
port_in_use() {
  (exec 3<>"/dev/tcp/127.0.0.1/$1") 2>/dev/null
}

check_docker() {
  command -v docker >/dev/null 2>&1 || die "docker was not found. Install Docker first: https://docs.docker.com/get-docker/"
  command -v curl >/dev/null 2>&1 || die "curl was not found. Install curl first."
  docker info >/dev/null 2>&1 || die "Cannot talk to the Docker daemon. Start Docker, or check that your user may use it."
  local v
  v="$(docker compose version --short 2>/dev/null)" || die "The Docker Compose plugin was not found. See https://docs.docker.com/compose/install/"
  v="${v#v}"
  version_ge "$v" "$MIN_COMPOSE" || die "Docker Compose $v is too old; this script needs $MIN_COMPOSE or later."
}

# Reads vm.max_map_count on a Linux host. It only reads; it never sets the value.
check_max_map_count() {
  local os engine current
  os="$(uname -s)"
  engine="$(docker info --format '{{.OperatingSystem}}' 2>/dev/null || true)"
  if [ "$os" != "Linux" ] || [[ "$engine" == "Docker Desktop"* ]]; then
    note "vm.max_map_count is not checked here: the containers run in a VM whose setting this script does not read."
    note "If OpenSearch exits at start, see Troubleshooting in the README (this is not verified for Docker Desktop, Colima, Rancher Desktop or Podman VMs)."
    return 0
  fi
  if current="$(sysctl -n vm.max_map_count 2>/dev/null)" && [ -n "$current" ]; then
    :
  elif [ -r /proc/sys/vm/max_map_count ]; then
    current="$(cat /proc/sys/vm/max_map_count)"
  else
    note "Could not read vm.max_map_count; make sure it is at least $MIN_MAP_COUNT."
    return 0
  fi
  case "$current" in
    '' | *[!0-9]*) die "Unexpected vm.max_map_count value: '$current'" ;;
  esac
  if ((current < MIN_MAP_COUNT)); then
    cat >&2 <<EOF
ERROR: vm.max_map_count is $current, but OpenSearch needs at least $MIN_MAP_COUNT.
This script does not change kernel settings. Run this command, then run the installer again:

    sudo sysctl -w vm.max_map_count=$MIN_MAP_COUNT

To keep the value after a reboot:

    echo 'vm.max_map_count=$MIN_MAP_COUNT' | sudo tee /etc/sysctl.d/99-fess.conf
EOF
    exit 1
  fi
  note "vm.max_map_count is $current (needs at least $MIN_MAP_COUNT)."
}

write_override() {
  local file="$1" project="$2" port="$3" os_port="$4"
  {
    echo "# Generated by install.sh. compose.yaml and compose-opensearch3.yaml next to this file are"
    echo "# the unmodified files of the docker-fess tag; the settings that differ are kept here."
    echo "services:"
    echo "  fess01:"
    if [ "$project" != "$DEFAULT_PROJECT" ]; then
      echo "    container_name: ${project}-fess01"
    fi
    echo "    ports: !override"
    echo "      - \"${port}:8080\""
    echo "  search01:"
    if [ "$project" != "$DEFAULT_PROJECT" ]; then
      echo "    container_name: ${project}-search01"
    fi
    if [ -n "$os_port" ]; then
      echo "    ports: !override"
      echo "      - \"127.0.0.1:${os_port}:9200\""
    else
      echo "    ports: !reset []"
    fi
  } >"$file"
}

# Fails when a container of the name belongs to a different Compose project.
check_container_name() {
  local name="$1" project="$2" owner
  if owner="$(docker inspect --format '{{index .Config.Labels "com.docker.compose.project"}}' "$name" 2>/dev/null)"; then
    [ "$owner" = "$project" ] || die "A container named '$name' already exists (Compose project '${owner:-none}'). Set FESS_PROJECT_NAME to another name, or remove that container."
  fi
}

wait_for_fess() {
  local port="$1" timeout="$2" waited=0 body
  while ((waited < timeout)); do
    if body="$(curl -fsS --max-time 5 "http://localhost:${port}/api/v2/health" 2>/dev/null)" &&
      [[ "$body" == *'"response":{"status":0'* ]]; then
      return 0
    fi
    sleep 3
    waited=$((waited + 3))
  done
  return 1
}

main() {
  local dir="fess-docker" force=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --dir)
        [ $# -ge 2 ] || die "--dir needs a directory name."
        dir="$2"
        shift 2
        ;;
      --force)
        force=1
        shift
        ;;
      -h | --help)
        usage
        exit 0
        ;;
      *) die "Unknown option: $1 (try --help)" ;;
    esac
  done

  local version="${FESS_VERSION:-$DEFAULT_VERSION}"
  local port="${FESS_HTTP_PORT:-8080}"
  local project="${FESS_PROJECT_NAME:-$DEFAULT_PROJECT}"
  local os_port="${FESS_OPENSEARCH_PORT:-}"
  local timeout="${FESS_WAIT_TIMEOUT:-300}"

  # Only a released N.N.N is accepted, so that "main" or "latest" can never name the files or the image.
  [[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "FESS_VERSION must be a released version such as $DEFAULT_VERSION (got '$version')."
  version_ge "$version" "$MIN_VERSION" || die "FESS_VERSION $version is older than $MIN_VERSION. This script is for $MIN_VERSION and later; earlier versions have not been tried with it."
  valid_port "$port" || die "FESS_HTTP_PORT must be a port number (got '$port')."
  [ -z "$os_port" ] || valid_port "$os_port" || die "FESS_OPENSEARCH_PORT must be a port number (got '$os_port')."
  [[ "$project" =~ ^[a-z0-9][a-z0-9_-]*$ ]] || die "FESS_PROJECT_NAME may contain only lowercase letters, digits, '-' and '_' (got '$project')."
  [[ "$timeout" =~ ^[0-9]+$ ]] || die "FESS_WAIT_TIMEOUT must be a number of seconds (got '$timeout')."

  info "Checking the environment"
  check_docker
  check_max_map_count

  local created=0
  if [ -e "$dir" ]; then
    [ "$force" -eq 1 ] || die "'$dir' already exists, so nothing was changed. Choose another name with --dir, or pass --force to reuse a directory of an earlier install."
    [ -d "$dir" ] || die "'$dir' is not a directory."
    # --force never writes into a directory that holds other files (for example --dir .).
    if [ -n "$(ls -A "$dir")" ] && [ ! -f "$dir/compose-install.yaml" ]; then
      die "'$dir' is not empty and has no compose-install.yaml, so it is not a directory of an earlier install. Nothing was changed."
    fi
  fi
  check_container_name "$([ "$project" = "$DEFAULT_PROJECT" ] && echo fess01 || echo "${project}-fess01")" "$project"
  check_container_name "$([ "$project" = "$DEFAULT_PROJECT" ] && echo search01 || echo "${project}-search01")" "$project"
  if [ "$force" -ne 1 ]; then
    port_in_use "$port" && die "Port $port is already in use. Pick another one with FESS_HTTP_PORT."
    [ -z "$os_port" ] || ! port_in_use "$os_port" || die "Port $os_port is already in use. Pick another one with FESS_OPENSEARCH_PORT."
  fi

  local base="$REPO_RAW/v$version/compose"
  info "Downloading the Compose files of docker-fess v$version into $dir/"
  [ -e "$dir" ] || created=1
  mkdir -p "$dir"
  local f
  # Fetch both files first and rename them only when both arrived, so that a failed run never
  # leaves the files of two different versions side by side.
  for f in compose.yaml compose-opensearch3.yaml; do
    curl -fsSL "$base/$f" -o "$dir/$f.part" || {
      # Leave nothing behind, so that the same command can be run again.
      if [ "$created" -eq 1 ]; then
        rm -rf -- "$dir"
      else
        rm -f -- "$dir/compose.yaml.part" "$dir/compose-opensearch3.yaml.part"
      fi
      die "Could not download $base/$f (is v$version a released docker-fess version?)."
    }
  done
  for f in compose.yaml compose-opensearch3.yaml; do
    mv "$dir/$f.part" "$dir/$f"
  done
  write_override "$dir/compose-install.yaml" "$project" "$port" "$os_port"
  # Compose reads these two variables from .env, so later commands in $dir need no -f or -p.
  printf 'COMPOSE_PROJECT_NAME=%s\nCOMPOSE_FILE=compose.yaml:compose-opensearch3.yaml:compose-install.yaml\n' "$project" >"$dir/.env"

  info "Starting Fess $version and OpenSearch (the first run pulls the images, which can take a while)"
  (cd "$dir" && docker compose up -d)

  info "Waiting for Fess to answer (up to ${timeout}s)"
  if ! wait_for_fess "$port" "$timeout"; then
    cat >&2 <<EOF
ERROR: Fess did not answer within ${timeout}s. The containers are still running.
Look at the logs:  cd $dir && docker compose logs fess01 search01
Check again later: curl http://localhost:${port}/api/v2/health
On Linux, OpenSearch exits at start when vm.max_map_count is below $MIN_MAP_COUNT (read it with: sysctl vm.max_map_count).
EOF
    exit 1
  fi

  cat <<EOF

Fess $version is running.

  Search:  http://localhost:${port}/
  Admin:   http://localhost:${port}/admin/

IMPORTANT: the administrator account is admin / admin until you change it.
Sign in at http://localhost:${port}/admin/ and set a new password right away
(Fess 15.10 and later ask for it at the first sign-in). Do not expose this
instance to a network before you have changed it.

Nothing is indexed yet: add a crawl configuration in the admin console
(Crawler > Web or File System) and start the "Default Crawler" job in System > Scheduler.

Manage the stack from $dir:
  cd $dir && docker compose ps       status
  cd $dir && docker compose down     stop and remove the containers (the index is kept)
  cd $dir && docker compose down -v  also delete the index
EOF
}

# Everything runs from main, called on the last line, so that a truncated download runs nothing.
main "$@"
