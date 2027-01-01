#!/usr/bin/env bash
#
# Quick installer for Fess with Docker Compose.
#
# Downloads the two Compose files of a released docker-fess tag (never "main" or "latest"),
# starts Fess and OpenSearch, and waits until the Fess health endpoint answers.
#
# The administrator ("admin") of a new installation gets a random password. It is printed at the end
# and stored as FESS_INITIAL_PASSWORD in the .env file of the install directory. Fess reads it only
# when it creates its user data, so no password is generated when the data volume already exists.
#
# A new installation also gets a random cipher key (app.cipher.key), with which Fess encrypts the
# passwords it saves, such as those of crawl configurations. It is stored as FESS_CIPHER_KEY in the
# same .env file. Fess needs it at every start, so keep that file as long as the data. No key is
# generated when the data volume already exists, because the data was saved under the previous one.
#
# Read it before you run it:
#   curl -fsSLO https://github.com/codelibs/docker-fess/releases/latest/download/install.sh
#   less install.sh
#   bash install.sh
#
# Options:
#   --sample  After Fess is up, crawl the Fess administrator guide (at most 50 pages of
#             fess.codelibs.org), so that the first search returns results. It uses an admin API
#             access token that it writes into the search engine and deletes when the crawl has
#             its first results.
#   --files DIR
#             Crawl the documents in the local folder DIR, which is mounted read-only into the Fess
#             container. Names that start with "." are skipped. Search results let the reader
#             download the files, so Fess then listens on 127.0.0.1 only.
#   --uninstall
#             Delete the stack of the install directory: containers, the data volumes with the index
#             and the settings, and the files this script made. It asks first. Docker images stay.
#   --ai [PROVIDER]
#             Turn on the AI search mode (experimental in Fess). PROVIDER is one of
#               ollama  (default) an Ollama that is already running, by default the one on this
#                       machine. The model has to be pulled before.
#               openai  the OpenAI API, with the key in OPENAI_API_KEY
#               gemini  the Google Gemini API, with the key in GEMINI_API_KEY
#             A missing key is asked for. It is stored in the .env file. Questions and the contents
#             of search results are sent to the provider.
#
# The script never uses sudo, never installs or starts software and never changes a kernel setting.
# When Docker or the host is not ready, it says what is wrong and which commands fix it.
#
# Environment overrides:
#   FESS_VERSION          Released version, N.N.N, 15.10.0 or later (default: 15.10.0, or the version
#                         already installed with --force). Earlier versions
#                         do not read the initial password from the environment. The Compose files come
#                         from the docker-fess tag vN.N.N and name the matching Fess and OpenSearch images.
#   FESS_HTTP_PORT        Host port for Fess (default: 8080).
#   FESS_BIND_ADDRESS     IPv4 address of the host that Fess listens on (default: all addresses, or
#                         127.0.0.1 with --files).
#   FESS_PROJECT_NAME     Compose project name (default: fess). Any other name also prefixes the
#                         container names (<name>-fess01, <name>-search01) so that stacks can coexist.
#   FESS_OPENSEARCH_PORT  Publish OpenSearch on 127.0.0.1:<port>. Not published by default, because
#                         the OpenSearch of this stack has its security plugin disabled.
#   FESS_WAIT_TIMEOUT     Seconds to wait for Fess after the containers start (default: 300).
#   FESS_SAMPLE_URL       Start page of --sample (default: the Fess administrator guide).
#   FESS_OLLAMA_URL       Ollama URL as the Fess container reaches it, with --ai
#                         (default: http://host.docker.internal:11434).
#   FESS_OLLAMA_MODEL     Ollama model, with --ai (default: gemma4:e4b).
#   FESS_OPENAI_MODEL     OpenAI model, with --ai openai (default: gpt-5.4-mini).
#   FESS_GEMINI_MODEL     Gemini model, with --ai gemini (default: gemini-3.5-flash-lite).
#   FESS_IMAGE_REGISTRY   Registry to pull the Fess and OpenSearch images from instead of ghcr.io,
#                         as host[:port][/path], such as a mirror of ghcr.io. The images keep the
#                         names codelibs/fess and codelibs/fess-opensearch. Stored in .env. The
#                         Compose files and this script still come from GitHub.
#
set -euo pipefail

# The path of this file, or empty when it is piped into bash. Read here, outside any function:
# inside one, bash 5.3 gives the path of the shell for a piped script.
readonly SCRIPT_PATH="${BASH_SOURCE[0]:-}"

# Bump this with the image tags in compose/compose.yaml when a docker-fess release tag is cut.
# The tag vN.N.N has to exist, because the Compose files are downloaded from it.
readonly DEFAULT_VERSION="15.10.0"
# The first version that reads the initial password from the environment.
readonly MIN_VERSION="15.10.0"
readonly DEFAULT_PROJECT="fess"
readonly REPO_RAW="https://raw.githubusercontent.com/codelibs/docker-fess"
# The branch or tag this installer downloads its other scripts from. A release replaces this line
# with its own tag (.github/pin-installer.sh), so that the files of one version are used together.
readonly INSTALLER_REF="main"
readonly RELEASE_URL="https://github.com/codelibs/docker-fess/releases/download"
readonly MIN_MAP_COUNT=262144
# 3.5 GiB: a machine or VM set to 4 GB reports a little less.
readonly MIN_MEMORY=3758096384
# The default of cluster.routing.allocation.disk.watermark.high of OpenSearch. At or above it, no
# index is created.
readonly DISK_LIMIT=90
# Restarts of a container during one run after which the installer gives up.
readonly MAX_RESTARTS=3
# "!override" and "!reset" in the generated override file need Compose 2.24.4 or later.
readonly MIN_COMPOSE="2.24.4"
readonly DEFAULT_SAMPLE_URL="https://fess.codelibs.org/stable/admin/index.html"
# The host name under which a container reaches the Docker host.
readonly HOST_ALIAS="host.docker.internal"
readonly DEFAULT_OLLAMA_URL="http://$HOST_ALIAS:11434"
# The default of rag.llm.ollama.model in fess-llm-ollama.
readonly DEFAULT_OLLAMA_MODEL="gemma4:e4b"
# The defaults of compose/compose-openai.yaml and compose/compose-gemini.yaml.
readonly DEFAULT_OPENAI_MODEL="gpt-5.4-mini"
readonly DEFAULT_GEMINI_MODEL="gemini-3.5-flash-lite"
readonly SAMPLE_TOKEN_DOC="/fess_config.access_token/_doc/install-sh-sample"

usage() {
  cat <<EOF
Usage: bash install.sh [--dir DIR] [--force] [--sample] [--files DIR] [--ai [PROVIDER]]
       bash install.sh --uninstall [--dir DIR]

Installs Fess and OpenSearch with Docker Compose into DIR (default: ./fess-docker).

  --dir DIR   Directory to create for the Compose files (default: fess-docker)
  --force     Use DIR although it exists, but only if it is empty or holds a previous install
              of this script (it has a compose-install.yaml). The files in it are overwritten
              (the password and cipher key in .env, the project name and the ports are kept) and the
              check for a busy port is skipped
  --sample    Crawl the Fess administrator guide after the start, so that search has results
  --files DIR Make the documents in the local folder DIR searchable. The folder is mounted
              read-only, and Fess then listens on 127.0.0.1 only
  --ai [PROVIDER]
              Turn on the AI search mode (experimental). PROVIDER is ollama (default, a running
              Ollama), openai or gemini (API key in OPENAI_API_KEY or GEMINI_API_KEY, or asked)
  --uninstall Delete the containers, the index, the settings and the generated files of the
              install in DIR, after you confirm it
  -h, --help  Show this help

Environment overrides: FESS_VERSION, FESS_HTTP_PORT, FESS_BIND_ADDRESS, FESS_PROJECT_NAME, FESS_OPENSEARCH_PORT,
FESS_WAIT_TIMEOUT, FESS_SAMPLE_URL, FESS_OLLAMA_URL, FESS_OLLAMA_MODEL, FESS_OPENAI_MODEL, FESS_GEMINI_MODEL,
FESS_IMAGE_REGISTRY, OPENAI_API_KEY, GEMINI_API_KEY. See the comments at the
top of this file.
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

os_name() {
  case "$(uname -s)" in
    Linux) echo linux ;;
    Darwin) echo mac ;;
    *) echo other ;;
  esac
}

# Quotes $1 for the shell when it needs it.
quote_arg() {
  case "$1" in
    '' | *[!A-Za-z0-9._/:=-]*) printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")" ;;
    *) printf '%s' "$1" ;;
  esac
}

# Prints the command that runs this installer again with the same options, plus $@.
rerun_command() {
  local args="" arg extra url
  for arg in ${ORIG_ARGS[@]+"${ORIG_ARGS[@]}"}; do
    args="$args $(quote_arg "$arg")"
  done
  for extra in "$@"; do
    case " $args " in
      *" $extra "*) ;;
      *) args="$args $extra" ;;
    esac
  done
  if [ -f "$SCRIPT_PATH" ]; then
    printf 'bash %s%s' "$(quote_arg "$SCRIPT_PATH")" "$args"
    return
  fi
  # A released installer names its own release, so that the rerun uses the same version.
  if [ "$INSTALLER_REF" = main ]; then
    url="$REPO_RAW/$INSTALLER_REF/install.sh"
  else
    url="$RELEASE_URL/$INSTALLER_REF/install.sh"
  fi
  if [ -n "$args" ]; then
    printf 'curl -fsSL %s | bash -s --%s' "$url" "$args"
  else
    printf 'curl -fsSL %s | bash' "$url"
  fi
}

# Stops with the problem $1 and the remaining arguments as the way to fix it. The installer itself
# never installs, starts or configures anything on the host.
die_env() {
  local problem="$1" line
  shift
  {
    printf 'ERROR: %s\n\nHow to fix it:\n' "$problem"
    for line in "$@"; do
      printf '    %s\n' "$line"
    done
    printf '\nThen run the installer again (with the same FESS_ variables, if you set any):\n'
    printf '    %s\n' "$(rerun_command)"
  } >&2
  exit 1
}

# The commands that make the Homebrew Compose plugin visible to docker.
compose_link_commands() {
  COMPOSE_LINK=(
    'mkdir -p ~/.docker/cli-plugins'
    'ln -sfn $(brew --prefix)/opt/docker-compose/bin/docker-compose ~/.docker/cli-plugins/docker-compose'
  )
}

docker_missing() {
  local -a fix
  case "$1" in
    linux)
      fix=(
        "Install Docker Engine (it includes the Compose plugin). One way is Docker's script:"
        '  curl -fsSL https://get.docker.com -o get-docker.sh'
        '  sudo sh get-docker.sh'
        'Or follow the steps for your distribution: https://docs.docker.com/engine/install/'
      )
      ;;
    mac)
      fix=(
        'Install Docker Desktop: https://docs.docker.com/desktop/setup/install/mac-install/'
        'Docker Desktop needs a paid subscription for larger companies:'
        '  https://docs.docker.com/subscription-billing/desktop-license/'
      )
      if command -v brew >/dev/null 2>&1; then
        compose_link_commands
        fix+=(
          'Or use Colima (free and open source):'
          '  brew install colima docker docker-compose'
          "  ${COMPOSE_LINK[0]}"
          "  ${COMPOSE_LINK[1]}"
          '  colima start --memory 4'
        )
      fi
      ;;
    *) fix=('Install Docker: https://docs.docker.com/get-docker/') ;;
  esac
  die_env "docker was not found." "${fix[@]}"
}

# $1 is the OS, $2 what docker said.
docker_unreachable() {
  local os="$1" said="${2%%$'\n'*}"
  local -a fix=()
  local app="${FESS_DOCKER_APP:-/Applications/Docker.app}"
  if [ "$os" = linux ] && [[ "$2" == *"permission denied"* ]]; then
    die_env "Your user may not use Docker. Docker said: $said" \
      'Add your user to the docker group:' \
      '  sudo usermod -aG docker $USER' \
      'Then log out and log in again (or restart the machine).' \
      'Note: members of the docker group have root-level access to this machine.'
  fi
  case "$os" in
    mac)
      if [ -d "$app" ]; then
        fix+=('Start Docker Desktop, and wait until it says that it is running:' '  open -a Docker')
      fi
      if command -v colima >/dev/null 2>&1; then
        fix+=('Start Colima:' '  colima start')
      fi
      [ ${#fix[@]} -gt 0 ] || fix=('Start Docker Desktop (open -a Docker) or Colima (colima start).')
      ;;
    *)
      fix=(
        'Start the Docker daemon:'
        '  sudo systemctl enable --now docker'
        'Rootless Docker:'
        '  systemctl --user start docker'
        "On WSL with Docker Desktop, turn on WSL integration for this distribution in Docker Desktop's settings."
      )
      ;;
  esac
  die_env "Cannot talk to the Docker daemon. Docker said: $said" "${fix[@]}"
}

# $1 is the OS, $2 the problem.
compose_unusable() {
  local -a fix
  case "$1" in
    mac)
      fix=('Update Docker Desktop.')
      if command -v brew >/dev/null 2>&1; then
        compose_link_commands
        fix+=('Or, with Colima:' '  brew install docker-compose' "  ${COMPOSE_LINK[0]}" "  ${COMPOSE_LINK[1]}")
      fi
      ;;
    *) fix=('Install or update the Compose plugin: https://docs.docker.com/compose/install/linux/') ;;
  esac
  die_env "$2" "${fix[@]}"
}

check_docker() {
  local os v said
  os="$(os_name)"
  command -v curl >/dev/null 2>&1 || die "curl was not found. Install curl first."
  command -v docker >/dev/null 2>&1 || docker_missing "$os"
  said="$(docker info 2>&1 >/dev/null)" || docker_unreachable "$os" "$said"
  v="$(docker compose version --short 2>/dev/null)" || compose_unusable "$os" "The Docker Compose plugin was not found."
  v="${v#v}"
  version_ge "$v" "$MIN_COMPOSE" || compose_unusable "$os" "Docker Compose $v is too old; this script needs $MIN_COMPOSE or later."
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

# Prints $1 random letters and digits. Nothing else, so that neither .env nor Compose, which
# interpolates "$", reads any character of it specially.
generate_secret() {
  local length="$1" secret=""
  while ((${#secret} < length)); do
    # head reads a fixed amount, so no command of the pipe ends with SIGPIPE under pipefail.
    secret+="$(head -c 256 /dev/urandom | LC_ALL=C tr -dc 'A-Za-z0-9')"
  done
  printf '%s' "${secret:0:length}"
}

# Stops unless the Ollama at $1 answers and has the model $2.
check_ollama() {
  local url="${1%/}" model="$2" tags="" host gateway
  local -a hosts=("")
  if [[ "$url" == *"$HOST_ALIAS"* ]]; then
    # The host reaches its own Ollama as localhost or, on Linux, possibly only at the address of the
    # Docker bridge, which is where the containers reach it.
    gateway="$(docker network inspect bridge --format '{{range .IPAM.Config}}{{.Gateway}} {{end}}' 2>/dev/null || true)"
    gateway="${gateway%% *}"
    hosts=(localhost)
    [ -z "$gateway" ] || hosts+=("$gateway")
  fi
  for host in "${hosts[@]}"; do
    tags="$(curl -fsS --max-time 10 "${url/$HOST_ALIAS/$host}/api/tags" 2>/dev/null)" && break
  done
  url="${url/$HOST_ALIAS/localhost}"
  [ -n "$tags" ] ||
    die "Ollama did not answer at $url. Install it (https://ollama.com/download), start it, then run: ollama pull $model"
  [[ "$model" == *:* ]] || model="$model:latest"
  [[ "$tags" == *"\"name\":\"$model\""* ]] || die "Ollama at $url has no model '$model'. Run: ollama pull $model"
}

write_override() {
  local file="$1" project="$2" port="$3" os_port="$4" password="$5" cipher_key="$6"
  local version="$7" ai_url="$8" ai_model="$9" bind="${10}" files_dir="${11}" ai="${12}"
  local fess_image="${13}" search_image="${14}"
  {
    echo "# Generated by install.sh. compose.yaml and compose-opensearch3.yaml next to this file are"
    echo "# the unmodified files of the docker-fess tag; the settings that differ are kept here."
    echo "services:"
    echo "  fess01:"
    [ -z "$fess_image" ] || echo "    image: $fess_image"
    if [ "$project" != "$DEFAULT_PROJECT" ]; then
      echo "    container_name: ${project}-fess01"
    fi
    if [[ "$ai_url" == *"$HOST_ALIAS"* ]]; then
      # Docker Desktop defines this name itself; Docker Engine on Linux needs the entry.
      echo "    extra_hosts:"
      echo "      - \"$HOST_ALIAS:host-gateway\""
    fi
    if [ -n "$password" ] || [ -n "$cipher_key" ] || [ -n "$ai" ]; then
      echo "    environment:"
    fi
    if [ -n "$password" ]; then
      echo "      # Read only when Fess creates its user data."
      echo "      - \"FESS_CONFIG_INDEX_USER_INITIAL_PASSWORD=\${FESS_INITIAL_PASSWORD}\""
    fi
    if [ -n "$cipher_key" ]; then
      echo "      # Encrypts the passwords Fess saves. Read at every start."
      echo "      - \"FESS_CONFIG_APP_CIPHER_KEY=\${FESS_CIPHER_KEY}\""
    fi
    if [ -n "$ai" ]; then
      local options="-Dfess.config.rag.chat.enabled=true -Dfess.config.rag.llm.${ai}.model=${ai_model} -Dfess.system.rag.llm.name=${ai}"
      echo "      # AI search mode (experimental) with ${ai}."
      echo "      - \"FESS_PLUGINS=fess-llm-${ai}:${version}\""
      if [ "$ai" = ollama ]; then
        options="$options -Dfess.config.rag.llm.ollama.api.url=${ai_url}"
      else
        local upper
        upper="$(printf '%s' "$ai" | tr 'a-z' 'A-Z')"
        echo "      - \"FESS_CONFIG_RAG_LLM_${upper}_API_KEY=\${FESS_${upper}_API_KEY}\""
      fi
      echo "      - \"FESS_JAVA_OPTS=${options}\""
    fi
    if [ -n "$files_dir" ]; then
      echo "    volumes:"
      echo "      - type: bind"
      echo "        source: \"\${FESS_FILES_DIR}\""
      echo "        target: /data/files"
      echo "        read_only: true"
    fi
    echo "    ports: !override"
    echo "      - \"${bind:+$bind:}${port}:8080\""
    echo "  search01:"
    [ -z "$search_image" ] || echo "    image: $search_image"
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

check_memory() {
  local total engine
  total="$(docker info --format '{{.MemTotal}}' 2>/dev/null || true)"
  [[ "$total" =~ ^[0-9]+$ ]] || return 0
  ((total < MIN_MEMORY)) || return 0
  printf 'WARNING: Docker has only %s MiB of memory; Fess and OpenSearch need at least 4 GB. OpenSearch may be killed.\n' \
    "$((total / 1024 / 1024))" >&2
  engine="$(docker info --format '{{.OperatingSystem}}' 2>/dev/null || true)"
  if [[ "$engine" == "Docker Desktop"* ]]; then
    note "To raise it: Docker Desktop > Settings > Resources."
  elif command -v colima >/dev/null 2>&1; then
    note "To raise it: colima stop && colima start --memory 4"
  fi
}

# Deletes what a run that stopped before Fess started has made, so that the same command works
# again. A data volume that stays would make the next run keep "admin" without a new password, so the
# files that hold the password are deleted only after the volume.
abort_new_install() {
  local dir="$1" volume="$2" created="$3" earlier="$4"
  compose_in "$dir" down >/dev/null 2>&1 && docker volume rm "$volume" >/dev/null 2>&1 || return 0
  # A directory of an earlier install is left as it is.
  [ "$earlier" -eq 0 ] || return 0
  if [ "$created" -eq 1 ]; then
    rm -rf -- "$dir"
  else
    rm -f -- "$dir/compose.yaml" "$dir/compose-opensearch3.yaml" "$dir/compose-install.yaml" "$dir/.env" "$dir/.up.log"
  fi
}

# Looks at the disk of the running OpenSearch. A new installation stops here when it is too full;
# Fess could not create its indices.
check_disk() {
  local dir="$1" volume="$2" has_data="$3" created="$4" earlier="$5" used
  used="$(compose_in "$dir" exec -T search01 df -P /usr/share/opensearch/data </dev/null 2>/dev/null |
    awk 'NR == 2 { sub(/%$/, "", $5); print $5 }')" || used=""
  [[ "$used" =~ ^[0-9]+$ ]] || return 0
  ((used >= DISK_LIMIT)) || return 0
  local problem="The disk that Docker uses is ${used}% full. OpenSearch does not create indices at ${DISK_LIMIT}% or more."
  if [ "$has_data" -eq 1 ]; then
    printf 'WARNING: %s Free some space.\n' "$problem" >&2
    return 0
  fi
  abort_new_install "$dir" "$volume" "$created" "$earlier"
  # What is left needs --force to be used again.
  [ ! -f "$dir/compose-install.yaml" ] || ORIG_ARGS+=(--force)
  die_env "$problem" \
    'See what uses the space:' \
    '  docker system df' \
    'Delete stopped containers, unused networks, dangling images and the build cache:' \
    '  docker system prune' \
    'With Docker Desktop, you can also enlarge its disk in Settings > Resources.'
}

# The container name of the service $2 in the Compose project $1.
container_name() {
  if [ "$1" = "$DEFAULT_PROJECT" ]; then
    printf '%s' "$2"
  else
    printf '%s-%s' "$1" "$2"
  fi
}

# Prints the Fess version that the Compose file of the install directory $1 names.
installed_version() {
  [ -f "$1/compose.yaml" ] || return 0
  sed -n 's|^ *image: ghcr\.io/codelibs/fess:\([0-9]*\.[0-9]*\.[0-9]*\).*|\1|p' "$1/compose.yaml" | head -n 1
}

# Prints the image that the Compose file $1 names, without the leading "ghcr.io/".
image_path() {
  sed -n 's|^ *image: ghcr\.io/\(codelibs/fess[a-z-]*:[A-Za-z0-9._-]*\)$|\1|p' "$1" | head -n 1
}

# Prints the command that runs the installer again with --force and the variable setting $1
# (NAME=value). With "curl ... | bash" the setting has to go to bash, not to curl.
rerun_with() {
  local cmd
  cmd="$(rerun_command --force)"
  case "$cmd" in
    *"| bash"*) printf '%s| %s bash%s' "${cmd%%| bash*}" "$1" "${cmd#*| bash}" ;;
    *) printf '%s %s' "$1" "$cmd" ;;
  esac
}

# Prints the API key of $1 (OPENAI or GEMINI) that the user types, or nothing without a terminal.
ask_api_key() {
  local key="" tty="${FESS_INSTALL_TTY:-/dev/tty}"
  { exec 4<"$tty"; } 2>/dev/null || return 0
  printf '%s_API_KEY (the input is not shown): ' "$1" >&2
  IFS= read -rs key <&4 || true
  printf '\n' >&2
  exec 4<&-
  printf '%s' "$key"
}

# Fails when containers of the project $2 were started from another directory than $1. Compose would
# replace them with the settings of $1, which lack the cipher key of that installation.
check_existing_stack() {
  local dir="$1" project="$2" service from=""
  for service in fess01 search01; do
    from="$(docker inspect --format '{{index .Config.Labels "com.docker.compose.project.working_dir"}}' \
      "$(container_name "$project" "$service")" 2>/dev/null)" || from=""
    [ -z "$from" ] || break
  done
  [ -n "$from" ] || return 0
  [ ! "$from" -ef "$dir" ] || return 0
  {
    printf 'ERROR: Containers of the Compose project "%s" already exist. They were made from %s.\n\nHow to fix it:\n' "$project" "$from"
    if [ -f "$from/compose-install.yaml" ]; then
      printf '    To change that installation, add --force and name its directory:\n'
      printf '      --force --dir %s\n' "$(quote_arg "$from")"
    else
      printf '    That directory has no installation any more. Remove its containers (the data stays):\n'
      printf '      docker compose -p %s down\n' "$project"
    fi
    printf '    For a second installation beside it, choose another project name, port and directory:\n'
    printf '      FESS_PROJECT_NAME=fess2  FESS_HTTP_PORT=9080  --dir fess2-docker\n'
  } >&2
  exit 1
}

# Fails when a container of the name belongs to a different Compose project.
check_container_name() {
  local name="$1" project="$2" owner
  if owner="$(docker inspect --format '{{index .Config.Labels "com.docker.compose.project"}}' "$name" 2>/dev/null)"; then
    [ "$owner" = "$project" ] || die "A container named '$name' already exists (Compose project '${owner:-none}'). Set FESS_PROJECT_NAME to another name, or remove that container."
  fi
}

# Runs "docker compose" for the install directory $1. A variable of the same name in the caller's
# environment would take precedence over .env, so those are removed.
compose_in() (
  cd "$1" || exit 1
  shift
  unset FESS_INITIAL_PASSWORD FESS_CIPHER_KEY FESS_FILES_DIR COMPOSE_PROJECT_NAME COMPOSE_FILE
  unset FESS_OPENAI_API_KEY FESS_GEMINI_API_KEY
  docker compose "$@"
)

# Starts the services $2... (all without them) and keeps what Compose says in $1/.up.log.
compose_up() {
  local dir="$1"
  shift
  compose_in "$dir" up -d "$@" 2>&1 | tee "$dir/.up.log"
}

# Prints "<id> <status> <oom killed> <restart count> <health>" of the container $1.
container_state() {
  docker inspect --format \
    '{{.Id}} {{.State.Status}} {{.State.OOMKilled}} {{.RestartCount}} {{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' \
    "$1" 2>/dev/null
}

# Says which commands fix the failure that the text $1 (and the reason $2) shows.
diagnose() {
  local logs="$1" reason="$2"
  local -a fix=()
  if [[ "$reason" == *"ran out of memory"* || "$logs" == *"java.lang.OutOfMemoryError"* ]]; then
    fix=(
      'Give Docker at least 4 GB of memory, or stop other containers.'
      'Docker Desktop: Settings > Resources. Colima: colima stop && colima start --memory 4'
    )
  elif [[ "$logs" == *"max virtual memory areas"* ]]; then
    fix=(
      "OpenSearch needs vm.max_map_count of at least $MIN_MAP_COUNT:"
      "  sudo sysctl -w vm.max_map_count=$MIN_MAP_COUNT"
    )
  elif [[ "$logs" == *"error setting rlimit type 8"* || "$logs" == *"memory is not locked"* ]]; then
    fix=(
      'OpenSearch has to lock its memory, and your Docker (rootless?) may not. Raise the limit:'
      '  sudo mkdir -p /etc/systemd/system/user@.service.d'
      "  printf '[Service]\\nLimitMEMLOCK=infinity\\n' | sudo tee /etc/systemd/system/user@.service.d/memlock.conf"
      '  sudo systemctl daemon-reload'
      'Log out and log in again, then: systemctl --user restart docker'
    )
  elif [[ "$logs" == *"port is already allocated"* || "$logs" == *"address already in use"* ]]; then
    fix=('A port is in use. Choose another one for Fess, for example:' "  $(rerun_with FESS_HTTP_PORT=9080)")
  elif [[ "$logs" == *"high disk watermark"* || "$logs" == *"flood stage disk watermark"* ||
    "$logs" == *"index_create_block"* || "$logs" == *"no space left on device"* ]]; then
    fix=(
      'The disk that Docker uses is full. See what uses the space:'
      '  docker system df'
    )
  elif [[ "$reason" == *" within "* ]]; then
    fix=(
      'A busy or slow machine can need longer than this. Give it more time, for example:'
      "  $(rerun_with FESS_WAIT_TIMEOUT=900)"
    )
  elif [[ "$reason" == *"keeps restarting"* ]]; then
    fix=(
      'The cause was not recognized; look at the logs above. Too little memory or a very busy machine'
      'often does this: give Docker at least 4 GB of memory, stop other containers, then run again.'
    )
  else
    fix=('The cause was not recognized. Look at the logs above.')
  fi
  printf '\nHow to fix it:\n' >&2
  printf '    %s\n' "${fix[@]}" >&2
}

# Stops because Fess or OpenSearch did not start. The containers are left as they are.
fail_start() {
  local dir="$1" reason="$2" logs
  logs="$(compose_in "$dir" logs --no-color --tail 200 search01 fess01 2>&1)" || true
  {
    printf 'ERROR: %s\n\nLast log lines:\n' "$reason"
    printf '%s\n' "$logs" | tail -n 30
  } >&2
  diagnose "$(cat "$dir/.up.log" 2>/dev/null || true)
$logs" "$reason"
  {
    printf '\nAll logs:  cd %s && docker compose logs fess01 search01\n' "$(quote_arg "$dir")"
    if grep -q '^FESS_INITIAL_PASSWORD=' "$dir/.env" 2>/dev/null; then
      printf 'The initial password of "admin" is FESS_INITIAL_PASSWORD in %s/.env\n' "$dir"
    fi
    printf '\nThen run the installer again (with the same FESS_ variables, if you set any):\n    %s\n' "$(rerun_command --force)"
  } >&2
  exit 1
}

# Stops when the container $2 cannot come up any more. $3 is its state before "up", so that the
# restarts of an earlier run are not counted.
check_container() {
  local dir="$1" name="$2" before="$3" state id status oom restarts health base=0
  local bid bstatus boom bcount rest
  # "unhealthy" is not the end: on a busy machine OpenSearch can take longer than its health check
  # allows and become healthy later.
  state="$(container_state "$name")" || return 0
  read -r id status oom restarts health <<<"$state"
  if [ -n "$before" ]; then
    read -r bid bstatus boom bcount rest <<<"$before"
    if [ "$bid" = "$id" ]; then
      base="$bcount"
      # The flag of an earlier run stays on a container that goes on running.
      [ "$boom" != true ] || oom=false
    fi
  fi
  [ "$oom" != true ] || fail_start "$dir" "$name ran out of memory."
  case "$status" in
    exited | dead) fail_start "$dir" "$name stopped." ;;
  esac
  # One or two restarts can recover, as when Fess gives up on a slow OpenSearch and starts again.
  ((${restarts:-0} - base < MAX_RESTARTS)) || fail_start "$dir" "$name keeps restarting."
}

progress() {
  local what="$1" waited="$2" timeout="$3"
  if ((waited > 0 && waited % 15 == 0)); then
    note "still waiting for $what (${waited}s / ${timeout}s)"
  fi
}

# Waits until the health check of the container $2 succeeds.
wait_healthy() {
  local dir="$1" name="$2" timeout="$3" before="$4" waited=0 state
  while ((waited < timeout)); do
    check_container "$dir" "$name" "$before"
    state="$(container_state "$name")" || state=""
    [[ "$state" != *" healthy" ]] || return 0
    sleep 3
    waited=$((waited + 3))
    progress OpenSearch "$waited" "$timeout"
  done
  fail_start "$dir" "OpenSearch did not become healthy within ${timeout}s."
}

# The URL of Fess as this host reaches it.
base_url() {
  local bind="$1" port="$2"
  case "$bind" in
    '' | 0.0.0.0) printf 'http://localhost:%s' "$port" ;;
    *) printf 'http://%s:%s' "$bind" "$port" ;;
  esac
}

# Warns when the Fess container cannot read the folder $2 that is mounted at /data/files.
check_files_readable() {
  local dir="$1" files_dir="$2" result count unreadable
  result="$(compose_in "$dir" exec -T -u fess fess01 sh -c \
    'find /data/files -mindepth 1 -name ".*" -prune -o -print 2>/dev/null | head -n 1000 | { n=0; u=0; while IFS= read -r f; do n=$((n+1)); [ -r "$f" ] || u=$((u+1)); done; echo "$n $u"; }' \
    </dev/null 2>/dev/null)" || return 0
  read -r count unreadable <<<"$result"
  [[ "$count" =~ ^[0-9]+$ && "$unreadable" =~ ^[0-9]+$ ]] || return 0
  if ((count == 0)) && [ -n "$(ls "$files_dir" 2>/dev/null)" ]; then
    printf 'WARNING: the files in %s are not visible in the Fess container.\n' "$files_dir" >&2
    note "Colima shares only your home directory by default. In Docker Desktop, see Settings > Resources > File sharing."
    note "On Linux, the folder has to be readable by uid 1001 (and allowed by SELinux)."
  elif ((unreadable > 0)); then
    printf 'WARNING: Fess cannot read %s of the files in %s, so they are not searchable.\n' "$unreadable" "$files_dir" >&2
    note "Fess reads them as uid 1001. This script does not change permissions or SELinux labels."
  fi
}

wait_for_fess() {
  local dir="$1" url="$2" timeout="$3" search="$4" search_before="$5" fess="$6" fess_before="$7"
  local waited=0 body
  while ((waited < timeout)); do
    if body="$(curl -fsS --max-time 5 "$url/api/v2/health" 2>/dev/null)" &&
      [[ "$body" == *'"response":{"status":0'* ]]; then
      return 0
    fi
    check_container "$dir" "$search" "$search_before"
    check_container "$dir" "$fess" "$fess_before"
    sleep 3
    waited=$((waited + 3))
    progress Fess "$waited" "$timeout"
  done
  fail_start "$dir" "Fess did not answer within ${timeout}s."
}

# Runs curl inside the OpenSearch container. $1 is the install directory, the rest curl arguments.
search_curl() {
  local dir="$1"
  shift
  compose_in "$dir" exec -T search01 curl -sS --max-time 30 "$@"
}

delete_sample_token() {
  local code
  code="$(search_curl "$1" -o /dev/null -w '%{http_code}' -X DELETE "http://localhost:9200${SAMPLE_TOKEN_DOC}?refresh=true" </dev/null 2>/dev/null)" || code=""
  # 404: the token was never created.
  [ "$code" = "200" ] || [ "$code" = "404" ] ||
    printf 'WARNING: could not delete the access token "install.sh sample". It expires within an hour; delete it in System > Access Token.\n' >&2
}

# Crawls the sample pages ($3, unless empty) and the mounted folder ($4 = 1) through the admin API. Runs in a subshell, so that the trap deletes the
# token however the function ends.
run_crawl() (
  dir="$1" url="$2" site="$3" files="$4"
  script="$dir/sample-crawl.sh"
  # A clone has the script next to install.sh; a downloaded install.sh fetches it.
  if [ -f "$SCRIPT_PATH" ] && [ -f "$(dirname "$SCRIPT_PATH")/sample-crawl.sh" ]; then
    source="$(dirname "$SCRIPT_PATH")/sample-crawl.sh"
    [ "$source" -ef "$script" ] || cp "$source" "$script" || exit 1
  else
    curl -fsSL "$REPO_RAW/$INSTALLER_REF/sample-crawl.sh" -o "$script" || die "Could not download sample-crawl.sh."
  fi
  token="$(generate_secret 40)"
  now="$(date +%s)000"
  trap 'delete_sample_token "$dir"' EXIT
  trap 'exit 1' INT TERM
  # The token goes on stdin, so that it is not visible in the process list.
  printf '{"name":"install.sh sample","token":"%s","permissions":["Radmin-api"],"expiredTime":%s,"createdBy":"install.sh","createdTime":%s,"updatedBy":"install.sh","updatedTime":%s}' \
    "$token" "$((now + 3600000))" "$now" "$now" |
    search_curl "$dir" -f -X PUT -H 'Content-Type: application/json' --data-binary @- \
      "http://localhost:9200${SAMPLE_TOKEN_DOC}?refresh=true" >/dev/null ||
    die "Could not create the access token for the sample crawl."
  FESS_ACCESS_TOKEN="$token" FESS_URL="$url" FESS_SAMPLE_URL="$site" FESS_FILES="$files" bash "$script" </dev/null
)

# The options as given, for the command that runs the installer again.
ORIG_ARGS=()

# Deletes the stack of the install directory $1, after the user has typed "yes".
uninstall() {
  local dir="$1" project="" answer="" tty="${FESS_INSTALL_TTY:-/dev/tty}"
  [ -f "$dir/compose-install.yaml" ] ||
    die "'$dir' is not the directory of an install by this script (it has no compose-install.yaml). Name it with --dir."
  # Without the project name, Compose would guess one from the directory and might delete another stack.
  [ ! -f "$dir/.env" ] || project="$(sed -n 's/^COMPOSE_PROJECT_NAME=//p' "$dir/.env")"
  [[ "$project" =~ ^[a-z0-9][a-z0-9_-]*$ ]] || die "$dir/.env does not name the Compose project, so nothing was deleted."
  check_docker
  cat <<EOF
This deletes:
  - the containers of the Compose project "$project"
  - the volumes ${project}_search01_data and ${project}_search01_dictionary: the index, the crawl
    settings and the users
  - the files this script made in $dir
Docker images and your own folders, such as one given to --files, are not touched.
EOF
  { exec 4<"$tty"; } 2>/dev/null || die "--uninstall asks for confirmation, so it needs a terminal."
  printf 'Type "yes" to delete them: ' >&2
  read -r answer <&4 || true
  exec 4<&-
  [ "$answer" = yes ] || die "Nothing was deleted."
  compose_in "$dir" down -v --remove-orphans || die "Docker Compose could not remove the stack. The files in $dir are kept."
  rm -f -- "$dir/compose.yaml" "$dir/compose-opensearch3.yaml" "$dir/compose-install.yaml" "$dir/.env" \
    "$dir/sample-crawl.sh" "$dir/.up.log"
  if rmdir -- "$dir" 2>/dev/null; then
    info "Removed Fess and $dir."
  else
    info "Removed Fess. $dir holds other files, so it is kept."
  fi
}

main() {
  local dir="fess-docker" force=0 sample=0 ai_arg="" files_arg="" files_requested=0 remove=0
  ORIG_ARGS=(${1+"$@"})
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
      --files)
        [ $# -ge 2 ] || die "--files needs a directory name."
        files_arg="$2"
        files_requested=1
        shift 2
        ;;
      --sample)
        sample=1
        shift
        ;;
      --ai)
        ai_arg=ollama
        case "${2:-}" in
          ollama | openai | gemini)
            ai_arg="$2"
            shift
            ;;
        esac
        shift
        ;;
      --uninstall)
        remove=1
        shift
        ;;
      -h | --help)
        usage
        exit 0
        ;;
      *) die "Unknown option: $1 (try --help)" ;;
    esac
  done

  if [ "$remove" -eq 1 ]; then
    [ "$force$sample$files_requested$ai_arg" = 000 ] || die "--uninstall takes no other option than --dir."
    uninstall "$dir"
    return 0
  fi

  # A re-run with --force keeps the Fess version of the earlier run, unless FESS_VERSION names one.
  local installed=""
  if [ "$force" -eq 1 ] && [ -f "$dir/compose-install.yaml" ]; then
    installed="$(installed_version "$dir")"
  fi
  local version="${FESS_VERSION:-${installed:-$DEFAULT_VERSION}}"
  local port="${FESS_HTTP_PORT:-}"
  local project="${FESS_PROJECT_NAME:-}"
  local os_port="${FESS_OPENSEARCH_PORT:-}"
  local timeout="${FESS_WAIT_TIMEOUT:-300}"
  # A re-run with --force keeps the project name and the ports of the earlier run, unless they are
  # given again. Otherwise it would start a second stack under the default name.
  if [ "$force" -eq 1 ] && [ -f "$dir/compose-install.yaml" ]; then
    if [ -z "$project" ] && [ -f "$dir/.env" ]; then
      project="$(sed -n 's/^COMPOSE_PROJECT_NAME=//p' "$dir/.env")"
    fi
    [ -n "$port" ] || port="$(sed -n 's/^ *- "\([0-9.]*:\)\{0,1\}\([0-9]*\):8080"$/\2/p' "$dir/compose-install.yaml")"
    [ -n "$os_port" ] || os_port="$(sed -n 's/^ *- "127\.0\.0\.1:\([0-9]*\):9200"$/\1/p' "$dir/compose-install.yaml")"
  fi
  port="${port:-8080}"
  project="${project:-$DEFAULT_PROJECT}"

  # A re-run keeps the folder of the earlier one.
  local files_dir=""
  if [ "$files_requested" -eq 1 ]; then
    [ -n "$files_arg" ] || die "--files needs a directory name, but it is empty."
    files_dir="$(CDPATH='' cd -- "$files_arg" 2>/dev/null && pwd -P)" || die "--files: '$files_arg' is not a directory that can be read."
  elif [ "$force" -eq 1 ] && [ -f "$dir/.env" ]; then
    files_dir="$(sed -n "s/^FESS_FILES_DIR='\(.*\)'$/\1/p" "$dir/.env")"
    [ -z "$files_dir" ] || [ -d "$files_dir" ] ||
      die "The folder of the earlier run, $files_dir, is gone. Name another with --files, or remove the FESS_FILES_DIR line from $dir/.env."
  fi
  [ "$files_dir" != / ] || die "--files: the whole file system cannot be indexed. Name a folder."
  case "$files_dir" in
    *"'"* | *$'\n'*) die "--files: the folder name may not contain a single quote or a line break." ;;
  esac

  # The address Fess listens on: FESS_BIND_ADDRESS, else that of the earlier run, else this machine only
  # when local files are served.
  local bind="${FESS_BIND_ADDRESS:-}"
  if [ -z "$bind" ] && [ "$force" -eq 1 ] && [ -f "$dir/compose-install.yaml" ]; then
    bind="$(sed -n 's/^ *- "\([0-9.]*\):[0-9]*:8080"$/\1/p' "$dir/compose-install.yaml")"
  fi
  if [ -z "$bind" ] && [ -n "$files_dir" ]; then
    bind=127.0.0.1
  fi
  [ -z "$bind" ] || [[ "$bind" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] || die "FESS_BIND_ADDRESS must be an IPv4 address (got '$bind')."
  local url
  url="$(base_url "$bind" "$port")"

  # A re-run keeps the AI search mode of the earlier one.
  local ai="" ai_url="" ai_model="" ai_key="" ai_upper="" stored_model=""
  if [ "$force" -eq 1 ] && [ -f "$dir/.env" ]; then
    ai="$(sed -n 's/^FESS_AI_PROVIDER=//p' "$dir/.env")"
    # An earlier version of this script stored only the Ollama settings.
    [ -n "$ai" ] || ! grep -q '^FESS_OLLAMA_MODEL=' "$dir/.env" || ai=ollama
  fi
  ai="${ai_arg:-$ai}"
  case "$ai" in
    "") ;;
    ollama)
      if [ "$force" -eq 1 ] && [ -f "$dir/.env" ]; then
        ai_url="$(sed -n 's/^FESS_OLLAMA_URL=//p' "$dir/.env")"
        stored_model="$(sed -n 's/^FESS_OLLAMA_MODEL=//p' "$dir/.env")"
      fi
      ai_url="${FESS_OLLAMA_URL:-${ai_url:-$DEFAULT_OLLAMA_URL}}"
      ai_model="${FESS_OLLAMA_MODEL:-${stored_model:-$DEFAULT_OLLAMA_MODEL}}"
      # Goes into a YAML string and JVM options, so no spaces, quotes or "$".
      [[ "$ai_url" =~ ^https?://[A-Za-z0-9._:/-]+$ ]] || die "FESS_OLLAMA_URL must be an http(s) URL (got '$ai_url')."
      ;;
    openai | gemini)
      ai_upper="$(printf '%s' "$ai" | tr 'a-z' 'A-Z')"
      local model_var="FESS_${ai_upper}_MODEL" key_var="${ai_upper}_API_KEY" default_var="DEFAULT_${ai_upper}_MODEL"
      if [ "$force" -eq 1 ] && [ -f "$dir/.env" ]; then
        ai_key="$(sed -n "s/^FESS_${ai_upper}_API_KEY=//p" "$dir/.env")"
        stored_model="$(sed -n "s/^FESS_${ai_upper}_MODEL=//p" "$dir/.env")"
      fi
      ai_model="${!model_var:-${stored_model:-${!default_var}}}"
      ai_key="${!key_var:-$ai_key}"
      ;;
    *) die "FESS_AI_PROVIDER in $dir/.env must be ollama, openai or gemini (got '$ai')." ;;
  esac
  [ -z "$ai" ] || [[ "$ai_model" =~ ^[A-Za-z0-9._:/-]+$ ]] ||
    die "The model name may contain only letters, digits, '.', '_', ':', '/' and '-' (got '$ai_model')."

  # A re-run keeps the registry of the earlier one.
  local registry="${FESS_IMAGE_REGISTRY:-}"
  if [ -z "$registry" ] && [ "$force" -eq 1 ] && [ -f "$dir/.env" ]; then
    registry="$(sed -n 's/^FESS_IMAGE_REGISTRY=//p' "$dir/.env")"
  fi
  registry="${registry%/}"
  # Goes into a YAML file, so a host name with an optional port and path, and nothing else.
  [ -z "$registry" ] || [[ "$registry" =~ ^[A-Za-z0-9.-]+(:[0-9]+)?(/[a-z0-9._-]+)*$ ]] ||
    die "FESS_IMAGE_REGISTRY must be host[:port][/path], without http:// (got '$registry')."

  # Only a released N.N.N is accepted, so that "main" or "latest" can never name the files or the image.
  [[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "FESS_VERSION must be a released version such as $DEFAULT_VERSION (got '$version')."
  version_ge "$version" "$MIN_VERSION" || die "FESS_VERSION $version is older than $MIN_VERSION. This script is for $MIN_VERSION and later; earlier versions do not read the initial password from the environment."
  [ -z "$installed" ] || version_ge "$version" "$installed" ||
    die "Downgrading is not supported: $dir has Fess $installed, and $version was asked for."
  valid_port "$port" || die "FESS_HTTP_PORT must be a port number (got '$port')."
  [ -z "$os_port" ] || valid_port "$os_port" || die "FESS_OPENSEARCH_PORT must be a port number (got '$os_port')."
  [[ "$project" =~ ^[a-z0-9][a-z0-9_-]*$ ]] || die "FESS_PROJECT_NAME may contain only lowercase letters, digits, '-' and '_' (got '$project')."
  [[ "$timeout" =~ ^[0-9]+$ ]] || die "FESS_WAIT_TIMEOUT must be a number of seconds (got '$timeout')."

  local sample_url="${FESS_SAMPLE_URL:-$DEFAULT_SAMPLE_URL}"
  [ "$sample" -eq 0 ] || [[ "$sample_url" =~ ^https?://[A-Za-z0-9._~:%-]+/[A-Za-z0-9._~%/-]*$ ]] ||
    die "FESS_SAMPLE_URL must be an http(s) URL with a path and without a query (got '$sample_url')."

  info "Checking the environment"
  check_docker
  check_memory
  check_max_map_count
  if [ "$ai" = ollama ]; then
    if [ -n "$ai_arg" ]; then
      check_ollama "$ai_url" "$ai_model"
    else
      (check_ollama "$ai_url" "$ai_model") ||
        note "Keeping the AI search mode of the earlier run anyway. To turn it off, remove the FESS_AI_PROVIDER and FESS_OLLAMA_ lines from $dir/.env."
    fi
  elif [ -n "$ai" ]; then
    [ -n "$ai_key" ] || ai_key="$(ask_api_key "$ai_upper")"
    [ -n "$ai_key" ] || die "No API key. Set ${ai_upper}_API_KEY and run the installer again."
    [[ "$ai_key" =~ ^[A-Za-z0-9._-]+$ ]] || die "${ai_upper}_API_KEY may contain only letters, digits, '.', '_' and '-'."
  fi

  if [ -n "$installed" ] && [ "$version" = "$installed" ] && ! version_ge "$installed" "$DEFAULT_VERSION"; then
    note "Fess $DEFAULT_VERSION is available; this run keeps $installed. To upgrade, read"
    note "https://github.com/codelibs/docker-fess/blob/main/UPGRADING.md, then run:"
    note "  $(rerun_with "FESS_VERSION=$DEFAULT_VERSION")"
  fi

  local created=0 earlier=0
  [ ! -f "$dir/compose-install.yaml" ] || earlier=1
  if [ -e "$dir" ]; then
    [ "$force" -eq 1 ] || die "'$dir' already exists, so nothing was changed. If Fess was installed there, pass --force to add options to it or to start it again; for a new installation, choose another name with --dir."
    [ -d "$dir" ] || die "'$dir' is not a directory."
    # --force never writes into a directory that holds other files (for example --dir .).
    if [ -n "$(ls -A "$dir")" ] && [ ! -f "$dir/compose-install.yaml" ]; then
      die "'$dir' is not empty and has no compose-install.yaml, so it is not a directory of an earlier install. Nothing was changed."
    fi
  fi
  check_container_name "$(container_name "$project" fess01)" "$project"
  check_container_name "$(container_name "$project" search01)" "$project"
  check_existing_stack "$dir" "$project"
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
  # Fess reads the initial password only when it creates its user data, and can read what it saved
  # only under the same cipher key. So the values of an earlier run are passed again, and new ones are
  # generated only when there is no data yet.
  local password="" cipher_key="" has_data=0 volume="${project}_search01_data"
  if [ -f "$dir/.env" ]; then
    password="$(sed -n 's/^FESS_INITIAL_PASSWORD=//p' "$dir/.env")"
    [[ "$password" =~ ^[A-Za-z0-9]*$ ]] || die "FESS_INITIAL_PASSWORD in $dir/.env may contain only letters and digits."
    cipher_key="$(sed -n 's/^FESS_CIPHER_KEY=//p' "$dir/.env")"
    # AES takes a key of 16, 24 or 32 bytes; Fess does not start with another length.
    [[ "$cipher_key" =~ ^([A-Za-z0-9]{16}|[A-Za-z0-9]{24}|[A-Za-z0-9]{32})?$ ]] || die "FESS_CIPHER_KEY in $dir/.env must be 16, 24 or 32 letters and digits."
  fi
  if docker volume inspect "$volume" >/dev/null 2>&1; then
    has_data=1
  fi
  if [ -z "$password" ] && [ "$has_data" -eq 0 ]; then
    password="$(generate_secret 20)"
  fi
  if [ -z "$cipher_key" ] && [ "$has_data" -eq 0 ]; then
    cipher_key="$(generate_secret 32)"
  fi

  # The downloaded files stay as they are (installed_version reads them), so another registry goes
  # into the override file.
  local fess_image="" search_image=""
  if [ -n "$registry" ]; then
    fess_image="$(image_path "$dir/compose.yaml")"
    search_image="$(image_path "$dir/compose-opensearch3.yaml")"
    [ -n "$fess_image" ] && [ -n "$search_image" ] ||
      die "The Compose files of v$version name no ghcr.io image, so FESS_IMAGE_REGISTRY cannot be applied."
    fess_image="$registry/$fess_image"
    search_image="$registry/$search_image"
  fi

  write_override "$dir/compose-install.yaml" "$project" "$port" "$os_port" "$password" "$cipher_key" \
    "$version" "$ai_url" "$ai_model" "$bind" "$files_dir" "$ai" "$fess_image" "$search_image"
  # .env can hold the password and the cipher key, so only its owner may read it.
  (umask 077 && : >>"$dir/.env")
  chmod 600 "$dir/.env"
  # Compose reads the first two variables from .env, so later commands in $dir need no -f or -p.
  {
    printf 'COMPOSE_PROJECT_NAME=%s\nCOMPOSE_FILE=compose.yaml:compose-opensearch3.yaml:compose-install.yaml\n' "$project"
    [ -z "$password" ] || printf 'FESS_INITIAL_PASSWORD=%s\n' "$password"
    [ -z "$cipher_key" ] || printf 'FESS_CIPHER_KEY=%s\n' "$cipher_key"
    [ -z "$files_dir" ] || printf "FESS_FILES_DIR='%s'\n" "$files_dir"
    [ -z "$registry" ] || printf 'FESS_IMAGE_REGISTRY=%s\n' "$registry"
    case "$ai" in
      ollama) printf 'FESS_AI_PROVIDER=ollama\nFESS_OLLAMA_URL=%s\nFESS_OLLAMA_MODEL=%s\n' "$ai_url" "$ai_model" ;;
      openai | gemini)
        printf 'FESS_AI_PROVIDER=%s\nFESS_%s_API_KEY=%s\nFESS_%s_MODEL=%s\n' "$ai" "$ai_upper" "$ai_key" "$ai_upper" "$ai_model"
        ;;
    esac
  } >"$dir/.env"

  local search_name fess_name search_before fess_before
  search_name="$(container_name "$project" search01)"
  fess_name="$(container_name "$project" fess01)"
  search_before="$(container_state "$search_name")" || search_before=""
  fess_before="$(container_state "$fess_name")" || fess_before=""

  info "Starting OpenSearch (the first run pulls the images, which can take a while)"
  compose_up "$dir" search01 || fail_start "$dir" "Docker Compose could not start OpenSearch."
  check_disk "$dir" "$volume" "$has_data" "$created" "$earlier"
  wait_healthy "$dir" "$search_name" "$timeout" "$search_before"

  info "Starting Fess $version"
  compose_up "$dir" || fail_start "$dir" "Docker Compose could not start Fess."

  info "Waiting for Fess to answer (up to ${timeout}s)"
  wait_for_fess "$dir" "$url" "$timeout" "$search_name" "$search_before" "$fess_name" "$fess_before"

  cat <<EOF

Fess $version is running.

  Search:  ${url}/
  Admin:   ${url}/admin/

EOF

  if [ "$has_data" -eq 0 ]; then
    cat <<EOF
Sign in to the admin console with:

  User:      admin
  Password:  ${password}

The password is stored in $dir/.env (FESS_INITIAL_PASSWORD). It is the initial
password: changing it in Fess does not update that file.
EOF
  elif [ -n "$password" ]; then
    cat <<EOF
The data of this installation already existed, so the password of "admin" is unchanged.
Its initial password is FESS_INITIAL_PASSWORD in $dir/.env; if you have changed
it in Fess since then, use the new one.
EOF
  else
    cat <<EOF
The data volume $volume already existed, so no password was set: "admin"
keeps the password that was set before. If none was ever set, it is still "admin";
sign in and change it right away. To start over instead, delete the data with
"docker compose down -v" in $dir and run this script again with --force.
EOF
  fi

  if [ -n "$cipher_key" ]; then
    cat <<EOF

Fess encrypts the passwords it saves with FESS_CIPHER_KEY in $dir/.env. Keep that
file as long as the data: without the same key they cannot be read. Another Fess
that uses the same OpenSearch needs the same key.
EOF
  else
    cat <<EOF

No cipher key was set, because the data volume already existed. If an earlier run of
this script set FESS_CIPHER_KEY for this data, add that line to $dir/.env and run
this script again with --force.
EOF
  fi

  if [ "$ai" = openai ] || [ "$ai" = gemini ]; then
    local provider_name=OpenAI
    [ "$ai" = openai ] || provider_name="Google Gemini"
    printf '\nAI search mode (experimental) is on, with the %s model %s:\n  %s/chat\n' "$provider_name" "$ai_model" "$url"
    echo "Your questions and the contents of search results are sent to $provider_name."
  elif [ "$ai" = ollama ]; then
    echo
    if compose_in "$dir" exec -T fess01 curl -fsS --max-time 10 "${ai_url%/}/api/tags" </dev/null >/dev/null 2>&1; then
      echo "AI search mode (experimental) is on, with the Ollama model ${ai_model}:"
      echo "  ${url}/chat"
    else
      cat <<EOF
WARNING: the Fess container cannot reach Ollama at $ai_url, so AI search does not answer.
On Linux, Ollama listens on 127.0.0.1 only by default. Set OLLAMA_HOST to the address of the
Docker bridge (docker network inspect bridge; usually 172.17.0.1) and restart Ollama. Do not open it to untrusted networks:
Ollama has no authentication.
EOF
    fi
  fi

  if [ -n "$files_dir" ]; then
    echo
    case "$bind" in
      127.*) echo "Fess listens on 127.0.0.1 only, because search results let the reader download the files in $files_dir." ;;
      *) printf 'WARNING: anyone who can reach port %s of this machine can search and download the files in %s.\n' "$port" "$files_dir" >&2 ;;
    esac
    check_files_readable "$dir" "$files_dir"
  fi

  local crawled=0
  if [ "$sample" -eq 1 ] || [ "$files_requested" -eq 1 ]; then
    echo
    info "Crawling"
    if run_crawl "$dir" "$url" "$([ "$sample" -eq 0 ] || echo "$sample_url")" "$files_requested"; then
      crawled=1
    else
      printf 'WARNING: there are no results yet. Fess itself is running; see System > Crawling Info in the admin console.\n' >&2
    fi
  fi

  if [ "$sample" -eq 0 ] && [ -z "$files_dir" ]; then
    cat <<EOF

Nothing is indexed yet: add a crawl configuration in the admin console
(Crawler > Web or File System) and start the "Default Crawler" job in System > Scheduler.
EOF
  elif [ "$crawled" -eq 1 ]; then
    cat <<EOF

To crawl your own content, add a crawl configuration in the admin console
(Crawler > Web or File System) and start the "Default Crawler" job in System > Scheduler.
To crawl again after your files changed, start that job again.
EOF
    [ "$sample" -eq 0 ] || echo 'Delete the "Sample:" crawl configuration there when you no longer need it.'
  fi

  local quoted_dir uninstall_command
  quoted_dir="$(quote_arg "$dir")"
  uninstall_command="$(ORIG_ARGS=(--uninstall --dir "$dir") && rerun_command)"
  cat <<EOF

Next steps:
  The admin console:
    https://fess.codelibs.org/stable/admin/index.html
  Crawl databases, cloud storage and other sources (data stores):
    https://fess.codelibs.org/stable/admin/dataconfig-guide.html
  Single sign-on, OCR and other settings:
    https://fess.codelibs.org/stable/config/index.html

Manage the stack from $dir:
  cd $quoted_dir && docker compose ps       status
  cd $quoted_dir && docker compose down     stop and remove the containers (the index is kept)
  cd $quoted_dir && docker compose down -v  also delete the index
Delete everything this script made:
  $uninstall_command

If Fess is useful to you, a star on GitHub helps others find it:
  https://github.com/codelibs/fess
EOF
}

# Everything runs from main, called on the last line, so that a truncated download runs nothing.
main "$@"
