#!/usr/bin/env bash
#
# Branch tests of install.sh. docker, curl, uname and the other tools that would touch the host are
# replaced by stubs, so nothing is installed or started.
#
#   /bin/bash test/install/run.sh [test-name...]
#
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd -P)"
readonly ROOT
readonly TOOLS="bash cat sed head tr grep chmod mkdir mv rm rmdir ls dirname date awk cp tail tee cut env find sort wc sh touch mktemp readlink"

# ---------------------------------------------------------------- stubs

write_stubs() {
  local bin="$1"
  cat >"$bin/uname" <<'EOF'
#!/bin/bash
echo "${STUB_UNAME:-Linux}"
EOF
  cat >"$bin/sysctl" <<'EOF'
#!/bin/bash
echo "${STUB_MAP_COUNT:-262144}"
EOF
  cat >"$bin/sleep" <<'EOF'
#!/bin/bash
exit 0
EOF
  cat >"$bin/sudo" <<'EOF'
#!/bin/bash
echo "sudo $*" >>"$CALLS"
exit 1
EOF
  cat >"$bin/docker" <<'EOF'
#!/bin/bash
echo "docker $*" >>"$CALLS"
case "$1" in
  info)
    case "${STUB_DOCKER:-ok}" in
      down) echo "Cannot connect to the Docker daemon at unix:///var/run/docker.sock." >&2; exit 1 ;;
      denied) echo "permission denied while trying to connect to the Docker daemon socket" >&2; exit 1 ;;
    esac
    case "$*" in
      *OperatingSystem*) echo "${STUB_ENGINE:-Ubuntu 24.04}" ;;
      *MemTotal*) echo "${STUB_MEMTOTAL:-8000000000}" ;;
    esac
    ;;
  volume)
    case "$2" in
      rm) [ "${STUB_VOLUME_RM_FAIL:-0}" != 1 ] ;;
      *) [ "${STUB_VOLUME:-0}" = 1 ] ;;
    esac
    ;;
  network) echo "172.17.0.1 " ;;
  inspect)
    case "$*" in
      *Config.Labels*)
        # Containers of the project "fess" that were started from $STUB_LABEL_DIR.
        [ -n "${STUB_LABEL_DIR:-}" ] || exit 1
        case "$*" in
          *working_dir*) echo "$STUB_LABEL_DIR" ;;
          *) echo fess ;;
        esac
        exit 0
        ;;
    esac
    name="${!#}"
    case "$name" in
      *search01) state="${STUB_STATE_search01:-id1 running false 0 healthy}" ;;
      *) state="${STUB_STATE_fess01:-id2 running false 0 starting}" ;;
    esac
    # Before "up" there is no container, unless the test says that one exists.
    [ -f "$STUB_DIR/up" ] || [ -n "${STUB_EXISTING:-}" ] || exit 1
    [ -f "$STUB_DIR/up" ] || state="$STUB_EXISTING"
    echo "$state"
    ;;
  compose)
    shift
    case "$1" in
      version)
        [ "${STUB_COMPOSE_VERSION:-2.30.0}" != missing ] || exit 1
        echo "${STUB_COMPOSE_VERSION:-2.30.0}"
        ;;
      up)
        if [ -n "${STUB_UP_ERROR:-}" ]; then echo "$STUB_UP_ERROR" >&2; exit 1; fi
        touch "$STUB_DIR/up"
        echo "Container started"
        ;;
      down) [ "${STUB_DOWN_FAIL:-0}" != 1 ] ;;
      logs) echo "${STUB_LOGS:-some log line}" ;;
      exec)
        case "$*" in
          *" df "*)
            echo "Filesystem 1024-blocks Used Available Capacity Mounted on"
            echo "overlay 100 50 50 ${STUB_DISK_PCT:-50}% /"
            ;;
          *"-u fess"*) echo "${STUB_FILES_CHECK:-1 0}" ;;
          *"search01 curl"*) cat >/dev/null 2>&1; printf 200 ;;
        esac
        ;;
    esac
    ;;
esac
EOF
  cat >"$bin/curl" <<'EOF'
#!/bin/bash
echo "curl $*" >>"$CALLS"
out="" url="" body="" prev="" method=GET
for a in "$@"; do
  case "$prev" in
    -o) out="$a" ;;
    -X) method="$a" ;;
    -d) body="$a" ;;
    -K) [ "$a" != - ] || cat >/dev/null ;;
  esac
  case "$a" in http://* | https://*) url="$a" ;; esac
  prev="$a"
done
case "$url" in
  */compose/compose-opensearch3.yaml)
    printf 'services:\n  search01:\n    image: ghcr.io/codelibs/fess-opensearch:3.10.1\n' >"$out"
    ;;
  */compose/compose.yaml)
    version="${url#*/docker-fess/v}"
    version="${version%%/*}"
    printf 'services:\n  fess01:\n    image: ghcr.io/codelibs/fess:%s\n' "$version" >"$out"
    ;;
  */api/v2/health)
    [ "${STUB_HEALTH:-1}" = 1 ] || exit 22
    echo '{"response":{"status":0}}'
    ;;
  */api/tags) echo '{"models":[{"name":"gemma4:e4b"}]}' ;;
  */api/v2/search) echo '{"response":{"status":0,"record_count":3}}' ;;
  */settings) echo '{"response":{"status":0,"settings":[]}}' ;;
  */setting)
    echo "body $body" >>"$CALLS"
    echo '{"response":{"status":0,"created":true}}'
    ;;
  */start) echo '{"response":{"status":0}}' ;;
esac
EOF
  if [ "${STUB_BREW:-0}" = 1 ]; then
    printf '#!/bin/bash\necho "brew $*" >>"$CALLS"\n' >"$bin/brew"
  fi
  if [ "${STUB_COLIMA:-0}" = 1 ]; then
    printf '#!/bin/bash\necho "colima $*" >>"$CALLS"\n' >"$bin/colima"
  fi
  find "$bin" -type f -exec chmod +x {} +
}

# ---------------------------------------------------------------- helpers

# Creates the sandbox of one run. A second call in the same test keeps the work directory.
sandbox() {
  mkdir -p "$T/bin" "$T/work" "$T/stub"
  local tool path
  for tool in $TOOLS; do
    path="$(command -v "$tool")" || continue
    ln -sf "$path" "$T/bin/$tool"
  done
  rm -f "$T/bin/brew" "$T/bin/colima" "$T/bin/docker"
  write_stubs "$T/bin"
  [ "${STUB_DOCKER:-ok}" != missing ] || rm -f "$T/bin/docker"
  rm -f "$T/stub/up"
  : >"$T/calls"
}

installer_env() {
  env PATH="$T/bin" CALLS="$T/calls" STUB_DIR="$T/stub" \
    FESS_HTTP_PORT="${FESS_HTTP_PORT-18765}" \
    FESS_DOCKER_APP="${FESS_DOCKER_APP:-$T/no-app}" \
    FESS_INSTALL_TTY="${FESS_INSTALL_TTY:-$T/no-tty/x}" \
    "$@"
}

# Runs install.sh (or $INSTALLER) in $T/work. Sets OUT and STATUS.
run_install() {
  sandbox
  OUT="$(cd "$T/work" && installer_env /bin/bash "${INSTALLER:-$ROOT/install.sh}" "$@" 2>&1)"
  STATUS=$?
}

# The same, with the script on stdin as in "curl ... | bash".
run_piped() {
  sandbox
  OUT="$(cd "$T/work" && installer_env /bin/bash -s -- "$@" <"${INSTALLER:-$ROOT/install.sh}" 2>&1)"
  STATUS=$?
}

fail() {
  FAILED=1
  printf '    %s\n' "$1"
}

assert_status() {
  [ "$STATUS" = "$1" ] || fail "status $STATUS, expected $1. Output: $OUT"
}
assert_contains() {
  [[ "$OUT" == *"$1"* ]] || fail "output lacks: $1"
}
assert_not_contains() {
  [[ "$OUT" != *"$1"* ]] || fail "output has: $1"
}
assert_called() {
  grep -qF -- "$1" "$T/calls" || fail "not called: $1"
}
assert_not_called() {
  ! grep -qF -- "$1" "$T/calls" || fail "called: $1"
}
assert_file_has() {
  grep -qF -- "$2" "$1" 2>/dev/null || fail "$1 lacks: $2"
}
assert_file_lacks() {
  ! grep -qF -- "$2" "$1" 2>/dev/null || fail "$1 has: $2"
}
assert_equals() {
  [ "$1" = "$2" ] || fail "'$1' != '$2'"
}

# ---------------------------------------------------------------- tests: Docker problems

test_linux_no_docker() {
  STUB_DOCKER=missing run_install
  assert_status 1
  assert_contains 'curl -fsSL https://get.docker.com -o get-docker.sh'
  assert_contains 'sudo sh get-docker.sh'
  assert_contains 'https://docs.docker.com/engine/install/'
  assert_not_called 'sudo '
}

test_mac_no_docker_brew() {
  export STUB_UNAME=Darwin STUB_BREW=1
  STUB_DOCKER=missing run_install
  assert_status 1
  assert_contains 'https://docs.docker.com/desktop/setup/install/mac-install/'
  assert_contains 'paid subscription'
  assert_contains 'https://docs.docker.com/subscription-billing/desktop-license/'
  assert_contains 'brew install colima docker docker-compose'
  assert_contains 'ln -sfn $(brew --prefix)/opt/docker-compose/bin/docker-compose ~/.docker/cli-plugins/docker-compose'
  assert_contains 'colima start --memory 4'
  assert_not_called 'brew '
}

test_mac_no_docker_no_brew() {
  STUB_UNAME=Darwin STUB_DOCKER=missing run_install
  assert_status 1
  assert_contains 'https://docs.docker.com/desktop/setup/install/mac-install/'
  assert_not_contains 'brew install'
}

test_linux_daemon_down() {
  STUB_DOCKER=down run_install
  assert_status 1
  assert_contains 'sudo systemctl enable --now docker'
  assert_contains 'systemctl --user start docker'
  assert_contains 'WSL integration'
  assert_not_called 'sudo '
}

test_linux_denied() {
  STUB_DOCKER=denied run_install
  assert_status 1
  assert_contains 'sudo usermod -aG docker $USER'
  assert_contains 'log out'
  assert_contains 'root-level'
}

test_mac_down_desktop() {
  mkdir -p "$T/Docker.app"
  export STUB_UNAME=Darwin FESS_DOCKER_APP="$T/Docker.app"
  STUB_DOCKER=down run_install
  assert_status 1
  assert_contains 'open -a Docker'
  assert_not_contains 'colima start'
}

test_mac_down_colima() {
  export STUB_UNAME=Darwin STUB_COLIMA=1
  STUB_DOCKER=down run_install
  assert_status 1
  assert_contains 'colima start'
  assert_not_contains 'open -a Docker'
  assert_not_called 'colima '
}

test_linux_old_compose() {
  STUB_COMPOSE_VERSION=2.20.0 run_install
  assert_status 1
  assert_contains '2.20.0'
  assert_contains 'https://docs.docker.com/compose/install/linux/'
}

test_mac_no_compose_brew() {
  export STUB_UNAME=Darwin STUB_BREW=1
  STUB_COMPOSE_VERSION=missing run_install
  assert_status 1
  assert_contains 'brew install docker-compose'
}

test_rerun_piped() {
  STUB_DOCKER=down run_piped --sample --dir 'my dir'
  assert_status 1
  assert_contains "curl -fsSL https://raw.githubusercontent.com/codelibs/docker-fess/main/install.sh | bash -s -- --sample --dir 'my dir'"
}

# A released installer must not send the user to main, which may not be released yet.
test_rerun_piped_released() {
  bash "$ROOT/.github/pin-installer.sh" v15.10.0-2 "$T/dist"
  INSTALLER="$T/dist/install.sh" STUB_DOCKER=down run_piped --sample
  assert_status 1
  assert_contains "curl -fsSL https://github.com/codelibs/docker-fess/releases/download/v15.10.0-2/install.sh | bash -s -- --sample"
  assert_not_contains '/main/install.sh'
}

# ---------------------------------------------------------------- tests: memory and disk

test_low_memory_warns() {
  STUB_MEMTOTAL=2147483648 run_install
  assert_status 0
  assert_contains 'WARNING: Docker has only 2048 MiB of memory'
  assert_contains 'at least 4 GB'
}

test_low_memory_docker_desktop() {
  export STUB_UNAME=Darwin STUB_ENGINE='Docker Desktop'
  STUB_MEMTOTAL=2147483648 run_install
  assert_contains 'Settings > Resources'
}

test_low_memory_colima() {
  export STUB_UNAME=Darwin STUB_COLIMA=1
  STUB_MEMTOTAL=2147483648 run_install
  assert_contains 'colima stop && colima start --memory 4'
}

test_enough_memory_silent() {
  STUB_MEMTOTAL=3900000000 run_install
  assert_status 0
  assert_not_contains 'WARNING'
  assert_contains 'Fess 15.10.0 is running.'
}

test_disk_full_new_install_stops() {
  STUB_DISK_PCT=91 STUB_VOLUME=0 run_install
  assert_status 1
  assert_contains '91% full'
  assert_contains '90%'
  assert_contains 'docker system df'
  assert_called 'compose up -d search01'
  ! grep -qx 'docker compose up -d' "$T/calls" || fail 'Fess was started'
  assert_called 'volume rm fess_search01_data'
  assert_not_called 'down -v'
  [ ! -e "$T/work/fess-docker" ] || fail 'the new directory is left'
}

test_disk_full_volume_not_removed_keeps_env() {
  STUB_DISK_PCT=91 STUB_VOLUME=0 STUB_VOLUME_RM_FAIL=1 run_install
  assert_status 1
  assert_file_has "$T/work/fess-docker/.env" 'FESS_INITIAL_PASSWORD='
  assert_contains '--force'
}

test_disk_full_existing_warns() {
  STUB_DISK_PCT=91 STUB_VOLUME=1 run_install
  assert_status 0
  assert_contains 'WARNING'
  assert_not_called 'volume rm'
  assert_not_called ' down'
}

# ---------------------------------------------------------------- tests: a failed start

assert_start_failed() {
  assert_status 1
  assert_contains 'Last log lines'
  assert_contains '--force'
}

test_exit_map_count() {
  export STUB_STATE_search01='id1 exited false 0 none'
  STUB_LOGS='max virtual memory areas vm.max_map_count [65530] is too low' run_install
  assert_start_failed
  assert_contains 'sudo sysctl -w vm.max_map_count=262144'
}

test_oom() {
  export STUB_STATE_search01='id1 running true 0 starting'
  run_install
  assert_start_failed
  assert_contains 'ran out of memory'
}

test_restart_loop() {
  export STUB_STATE_search01='id1 restarting false 3 starting'
  run_install
  assert_start_failed
  assert_contains 'keeps restarting'
  assert_contains 'memory'
}

# Fess gives up when OpenSearch is slow, Docker starts it again and it comes up.
test_a_single_restart_is_waited_out() {
  export STUB_STATE_search01='id1 running false 1 healthy' STUB_STATE_fess01='id2 restarting false 2 starting'
  run_install
  assert_status 0
}

test_restarts_of_an_earlier_run_are_not_a_loop() {
  export STUB_EXISTING='id1 running false 3 healthy'
  export STUB_STATE_search01='id1 running false 3 healthy' STUB_STATE_fess01='id1 running false 3 healthy'
  run_install
  assert_status 0
}

test_up_fails_memlock() {
  STUB_UP_ERROR='error setting rlimit type 8: operation not permitted' run_install
  assert_start_failed
  assert_contains 'LimitMEMLOCK=infinity'
}

test_up_fails_port() {
  STUB_UP_ERROR='Bind for 0.0.0.0:18765 failed: port is already allocated' run_install
  assert_start_failed
  assert_contains 'FESS_HTTP_PORT'
}

test_disk_watermark() {
  export STUB_STATE_search01='id1 exited false 0 none'
  STUB_LOGS='high disk watermark [90%] exceeded' run_install
  assert_start_failed
  assert_contains 'docker system df'
}

test_low_disk_watermark_is_not_the_cause() {
  export STUB_STATE_search01='id1 exited false 0 none'
  STUB_LOGS='low disk watermark [85%] exceeded' run_install
  assert_start_failed
  assert_not_contains 'docker system df'
}

test_timeout_progress() {
  export FESS_WAIT_TIMEOUT=30
  STUB_HEALTH=0 run_install
  assert_start_failed
  assert_contains 'still waiting for Fess (15s / 30s)'
  assert_contains 'did not answer within 30s'
  assert_contains 'FESS_INITIAL_PASSWORD'
}

test_rerun_after_failure() {
  FESS_WAIT_TIMEOUT=6 STUB_HEALTH=0 run_install
  assert_status 1
  local before
  before="$(grep -E '^FESS_(INITIAL_PASSWORD|CIPHER_KEY)=' "$T/work/fess-docker/.env")"
  STUB_VOLUME=1 run_install --force
  assert_status 0
  assert_equals "$before" "$(grep -E '^FESS_(INITIAL_PASSWORD|CIPHER_KEY)=' "$T/work/fess-docker/.env")"
}

test_unhealthy_is_waited_for() {
  export STUB_STATE_search01='id1 running false 0 unhealthy' FESS_WAIT_TIMEOUT=30
  run_install
  assert_start_failed
  assert_contains 'did not become healthy within 30s'
  assert_contains 'FESS_WAIT_TIMEOUT'
}

test_unhealthy_fess_that_answers_succeeds() {
  export STUB_STATE_fess01='id2 running false 0 unhealthy'
  run_install
  assert_status 0
}

test_jvm_option_is_not_out_of_memory() {
  export STUB_STATE_search01='id1 exited false 0 none'
  STUB_LOGS='JVM arguments [-XX:+HeapDumpOnOutOfMemoryError]' run_install
  assert_start_failed
  assert_not_contains 'at least 4 GB'
}

test_java_out_of_memory() {
  export STUB_STATE_search01='id1 exited false 0 none'
  STUB_LOGS='java.lang.OutOfMemoryError: Java heap space' run_install
  assert_start_failed
  assert_contains 'at least 4 GB'
}

# ---------------------------------------------------------------- tests: versions

test_force_keeps_version() {
  FESS_VERSION=15.11.0 run_install
  assert_status 0
  STUB_VOLUME=1 run_install --force
  assert_status 0
  assert_called '/v15.11.0/compose/compose.yaml'
  assert_contains 'Fess 15.11.0 is running.'
}

test_force_notes_newer() {
  FESS_VERSION=15.10.0 run_install
  sed 's/^readonly DEFAULT_VERSION=.*/readonly DEFAULT_VERSION="15.10.1"/' "$ROOT/install.sh" >"$T/install.sh"
  STUB_VOLUME=1 INSTALLER="$T/install.sh" run_install --force
  assert_status 0
  assert_contains 'FESS_VERSION=15.10.1 bash'
  assert_contains 'UPGRADING.md'
  assert_called '/v15.10.0/compose/compose.yaml'
}

test_force_refuses_downgrade() {
  FESS_VERSION=15.11.0 run_install
  cp "$T/work/fess-docker/.env" "$T/env.before"
  FESS_VERSION=15.10.0 STUB_VOLUME=1 run_install --force
  assert_status 1
  assert_contains 'Downgrading'
  assert_file_has "$T/work/fess-docker/compose.yaml" 'fess:15.11.0'
  assert_equals "$(cat "$T/env.before")" "$(cat "$T/work/fess-docker/.env")"
}

# ---------------------------------------------------------------- tests: FESS_IMAGE_REGISTRY

test_image_registry() {
  FESS_IMAGE_REGISTRY=mirror.example.test:5000/ghcr/ run_install
  assert_status 0
  local override="$T/work/fess-docker/compose-install.yaml"
  assert_file_has "$override" 'image: mirror.example.test:5000/ghcr/codelibs/fess:15.10.0'
  assert_file_has "$override" 'image: mirror.example.test:5000/ghcr/codelibs/fess-opensearch:3.10.1'
  assert_file_has "$T/work/fess-docker/.env" 'FESS_IMAGE_REGISTRY=mirror.example.test:5000/ghcr'
  # The downloaded files stay as released; installed_version reads them.
  assert_file_has "$T/work/fess-docker/compose.yaml" 'image: ghcr.io/codelibs/fess:15.10.0'
}

test_force_keeps_image_registry() {
  FESS_IMAGE_REGISTRY=mirror.example.test run_install
  STUB_VOLUME=1 FESS_VERSION=15.11.0 run_install --force
  assert_status 0
  assert_file_has "$T/work/fess-docker/compose-install.yaml" 'image: mirror.example.test/codelibs/fess:15.11.0'
  assert_file_has "$T/work/fess-docker/.env" 'FESS_IMAGE_REGISTRY=mirror.example.test'
}

test_no_image_registry() {
  run_install
  assert_status 0
  assert_file_lacks "$T/work/fess-docker/compose-install.yaml" 'image:'
  assert_file_lacks "$T/work/fess-docker/.env" 'FESS_IMAGE_REGISTRY'
}

test_image_registry_invalid() {
  local bad
  for bad in https://mirror.example.test 'mirror example' 'mirror.test/a"b' '$(id)'; do
    FESS_IMAGE_REGISTRY="$bad" run_install
    assert_status 1
    assert_contains 'FESS_IMAGE_REGISTRY'
    assert_not_called 'compose up'
  done
}

# ---------------------------------------------------------------- tests: --files

# Creates $T/$1 with one file and sets DOCS to its resolved path.
make_docs() {
  mkdir -p "$T/$1"
  echo hello >"$T/$1/a.txt"
  DOCS="$(cd "$T/$1" && pwd -P)"
}

readonly OVERRIDE=work/fess-docker/compose-install.yaml

test_files_binds_localhost() {
  make_docs docs
  run_install --files "$T/docs"
  assert_status 0
  assert_file_has "$T/$OVERRIDE" '"127.0.0.1:18765:8080"'
  assert_file_has "$T/$OVERRIDE" 'source: "${FESS_FILES_DIR}"'
  assert_file_has "$T/$OVERRIDE" 'target: /data/files'
  assert_file_has "$T/$OVERRIDE" 'read_only: true'
  assert_file_has "$T/work/fess-docker/.env" "FESS_FILES_DIR='$DOCS'"
  assert_contains '127.0.0.1 only'
}

test_files_spaces_japanese() {
  make_docs '私の 文書'
  run_install --files "$T/私の 文書"
  assert_status 0
  assert_file_has "$T/work/fess-docker/.env" "FESS_FILES_DIR='$DOCS'"
  STUB_VOLUME=1 run_install --force
  assert_status 0
  assert_file_has "$T/work/fess-docker/.env" "FESS_FILES_DIR='$DOCS'"
  assert_file_has "$T/$OVERRIDE" '"127.0.0.1:18765:8080"'
  assert_file_has "$T/$OVERRIDE" 'target: /data/files'
  assert_not_called 'default_crawler/start'
}

test_files_rejects() {
  make_docs docs
  mkdir -p "$T/it's"
  local bad
  for bad in / "$T/missing" "$T/docs/a.txt" "$T/it's"; do
    run_install --files "$bad"
    assert_status 1
    assert_not_called 'compose up'
  done
}

test_files_bind_override() {
  make_docs docs
  FESS_BIND_ADDRESS=0.0.0.0 run_install --files "$T/docs"
  assert_status 0
  assert_file_has "$T/$OVERRIDE" '"0.0.0.0:18765:8080"'
  assert_contains 'WARNING'
  assert_contains 'anyone who can reach'
}

test_bind_address_is_used_for_the_health_check() {
  FESS_BIND_ADDRESS=192.168.1.5 run_install
  assert_status 0
  assert_called 'http://192.168.1.5:18765/api/v2/health'
  assert_contains 'http://192.168.1.5:18765/'
}

test_bind_address_invalid() {
  FESS_BIND_ADDRESS=example.com run_install
  assert_status 1
  assert_contains 'FESS_BIND_ADDRESS'
}

test_no_files_unchanged() {
  run_install
  assert_file_has "$T/$OVERRIDE" '- "18765:8080"'
  assert_file_lacks "$T/$OVERRIDE" '/data/files'
}

test_force_keeps_the_port_of_a_bound_install() {
  make_docs docs
  FESS_HTTP_PORT=19000 run_install --files "$T/docs"
  STUB_VOLUME=1 FESS_HTTP_PORT= run_install --force
  assert_file_has "$T/$OVERRIDE" '"127.0.0.1:19000:8080"'
}

test_files_empty_in_container() {
  make_docs docs
  STUB_FILES_CHECK='0 0' run_install --files "$T/docs"
  assert_status 0
  assert_contains 'WARNING'
  assert_contains 'not visible'
}

test_files_unreadable_warns() {
  make_docs docs
  STUB_FILES_CHECK='5 1' run_install --files "$T/docs"
  assert_status 0
  assert_contains 'WARNING'
  assert_contains 'uid 1001'
}

test_files_and_sample_start_once() {
  make_docs docs
  run_install --sample --files "$T/docs"
  assert_status 0
  assert_equals "$(grep -c 'scheduler/default_crawler/start' "$T/calls")" 1
  assert_called '/api/admin/webconfig/setting'
  assert_called '/api/admin/fileconfig/setting'
  assert_called 'file:/data/files/'
  assert_contains 'The crawl has indexed its first'
}

test_sample_alone_makes_no_file_config() {
  run_install --sample
  assert_status 0
  assert_not_called 'fileconfig'
}

# ---------------------------------------------------------------- tests: --ai

test_ai_default_ollama() {
  run_install --ai --sample
  assert_status 0
  assert_file_has "$T/work/fess-docker/.env" 'FESS_AI_PROVIDER=ollama'
  assert_file_has "$T/$OVERRIDE" 'fess-llm-ollama:15.10.0'
  assert_file_has "$T/$OVERRIDE" 'rag.llm.name=ollama'
}

test_ai_openai_env_key() {
  OPENAI_API_KEY=sk-test_123 run_install --ai openai
  assert_status 0
  local env_file="$T/work/fess-docker/.env"
  assert_file_has "$env_file" 'FESS_OPENAI_API_KEY=sk-test_123'
  assert_equals "$(ls -l "$env_file" | cut -c1-10)" '-rw-------'
  assert_file_lacks "$T/$OVERRIDE" 'sk-test_123'
  assert_not_contains 'sk-test_123'
  assert_not_called 'sk-test_123'
  assert_file_has "$T/$OVERRIDE" 'fess-llm-openai:15.10.0'
  assert_file_has "$T/$OVERRIDE" 'FESS_CONFIG_RAG_LLM_OPENAI_API_KEY=${FESS_OPENAI_API_KEY}'
  assert_file_has "$T/$OVERRIDE" 'rag.llm.openai.model=gpt-5.4-mini'
  assert_file_has "$T/$OVERRIDE" 'rag.llm.name=openai'
  assert_contains 'sent to OpenAI'
}

test_ai_gemini_prompt() {
  echo AIzaTest >"$T/tty"
  FESS_INSTALL_TTY="$T/tty" run_install --ai gemini
  assert_status 0
  assert_file_has "$T/work/fess-docker/.env" 'FESS_GEMINI_API_KEY=AIzaTest'
  assert_file_has "$T/$OVERRIDE" 'rag.llm.gemini.model=gemini-3.5-flash-lite'
  assert_not_contains 'AIzaTest'
}

test_ai_no_key_no_tty() {
  run_install --ai openai
  assert_status 1
  assert_contains 'OPENAI_API_KEY'
  assert_not_called 'compose up'
}

test_ai_bad_key() {
  OPENAI_API_KEY='sk test' run_install --ai openai
  assert_status 1
  assert_not_called 'compose up'
}

test_ai_force_keeps_and_switches() {
  OPENAI_API_KEY=sk-keep FESS_OPENAI_MODEL=my-model run_install --ai openai
  STUB_VOLUME=1 run_install --force
  assert_status 0
  assert_file_has "$T/work/fess-docker/.env" 'FESS_OPENAI_API_KEY=sk-keep'
  assert_file_has "$T/$OVERRIDE" 'rag.llm.openai.model=my-model'
  STUB_VOLUME=1 GEMINI_API_KEY=AIzaNew run_install --force --ai gemini
  assert_status 0
  assert_file_lacks "$T/$OVERRIDE" 'fess-llm-openai'
  assert_file_lacks "$T/work/fess-docker/.env" 'sk-keep'
  assert_file_has "$T/$OVERRIDE" 'fess-llm-gemini:15.10.0'
}

test_ai_legacy_env() {
  run_install --ai
  grep -v '^FESS_AI_PROVIDER=' "$T/work/fess-docker/.env" >"$T/env"
  cp "$T/env" "$T/work/fess-docker/.env"
  STUB_VOLUME=1 run_install --force
  assert_status 0
  assert_file_has "$T/$OVERRIDE" 'fess-llm-ollama:15.10.0'
}

test_ai_defaults_match_compose() {
  local name value
  for name in OPENAI GEMINI; do
    value="$(sed -n "s/^readonly DEFAULT_${name}_MODEL=\"\(.*\)\"/\1/p" "$ROOT/install.sh")"
    [ -n "$value" ] || fail "no DEFAULT_${name}_MODEL"
    assert_file_has "$ROOT/compose/compose-$(echo "$name" | tr A-Z a-z).yaml" "\${${name}_MODEL:-$value}"
  done
}

# ---------------------------------------------------------------- tests: --uninstall

# Installs, then runs --uninstall with $1 typed as the answer.
uninstall_with_answer() {
  run_install
  echo "$1" >"$T/tty"
  shift
  FESS_INSTALL_TTY="$T/tty" run_install --uninstall "$@"
}

assert_nothing_uninstalled() {
  assert_status 1
  assert_not_called 'compose down'
}

test_uninstall_yes() {
  uninstall_with_answer yes
  assert_status 0
  assert_contains 'fess_search01_data'
  assert_called 'compose down -v --remove-orphans'
  [ ! -e "$T/work/fess-docker" ] || fail 'the directory is left'
}

test_uninstall_no() {
  uninstall_with_answer y
  assert_nothing_uninstalled
  assert_file_has "$T/work/fess-docker/.env" 'FESS_CIPHER_KEY='
}

test_uninstall_no_tty() {
  run_install
  run_install --uninstall
  assert_nothing_uninstalled
  assert_contains 'terminal'
}

test_uninstall_not_an_install() {
  mkdir -p "$T/work/fess-docker"
  echo yes >"$T/tty"
  FESS_INSTALL_TTY="$T/tty" run_install --uninstall
  assert_nothing_uninstalled
}

test_uninstall_no_env() {
  run_install
  rm "$T/work/fess-docker/.env"
  echo yes >"$T/tty"
  FESS_INSTALL_TTY="$T/tty" run_install --uninstall
  assert_nothing_uninstalled
  assert_file_has "$T/$OVERRIDE" 'services:'
}

test_uninstall_with_other_options() {
  uninstall_with_answer yes --sample
  assert_nothing_uninstalled
}

test_uninstall_keeps_other_files() {
  run_install
  echo mine >"$T/work/fess-docker/notes.txt"
  echo yes >"$T/tty"
  FESS_INSTALL_TTY="$T/tty" run_install --uninstall
  assert_status 0
  assert_file_has "$T/work/fess-docker/notes.txt" 'mine'
  [ ! -e "$T/work/fess-docker/.env" ] || fail '.env is left'
}

test_uninstall_down_fails() {
  STUB_DOWN_FAIL=1 uninstall_with_answer yes
  assert_status 1
  assert_file_has "$T/work/fess-docker/.env" 'COMPOSE_PROJECT_NAME=fess'
}

# ---------------------------------------------------------------- tests: the closing message

test_next_steps() {
  run_install --dir 'my fess'
  assert_status 0
  assert_contains 'https://fess.codelibs.org/stable/admin/index.html'
  assert_contains 'https://fess.codelibs.org/stable/admin/dataconfig-guide.html'
  assert_contains 'https://fess.codelibs.org/stable/config/index.html'
  assert_contains "install.sh --uninstall --dir 'my fess'"
  assert_contains "cd 'my fess' && docker compose ps"
}

# ---------------------------------------------------------------- tests: review findings

test_second_dir_does_not_take_over() {
  run_install
  STUB_LABEL_DIR="$T/work/fess-docker" STUB_VOLUME=1 run_install --dir second
  assert_status 1
  assert_contains 'already exist'
  assert_contains '--force --dir'
  assert_contains 'FESS_PROJECT_NAME'
  assert_not_called 'compose up'
  [ ! -e "$T/work/second" ] || fail 'the second directory was created'
}

test_force_of_the_same_dir_is_allowed() {
  run_install
  STUB_LABEL_DIR="$T/work/fess-docker" STUB_VOLUME=1 run_install --force
  assert_status 0
}

test_containers_of_a_removed_dir() {
  STUB_LABEL_DIR="$T/gone" run_install
  assert_status 1
  assert_contains 'docker compose -p fess down'
  assert_not_called 'compose up'
}

test_existing_dir_message_names_force() {
  run_install
  run_install
  assert_status 1
  assert_contains 'add options to it'
}

test_rerun_after_disk_full_in_an_empty_dir() {
  mkdir -p "$T/work/d"
  STUB_DISK_PCT=91 run_install --dir d --force
  assert_status 1
  run_install --dir d --force
  assert_status 0
}

test_timeout_hint_is_a_command() {
  export FESS_WAIT_TIMEOUT=6
  STUB_HEALTH=0 run_install
  assert_contains "FESS_WAIT_TIMEOUT=900 bash $ROOT/install.sh --force"
}

test_timeout_hint_piped() {
  export FESS_WAIT_TIMEOUT=6
  STUB_HEALTH=0 run_piped
  assert_contains '| FESS_WAIT_TIMEOUT=900 bash -s -- --force'
}

test_port_hint_is_a_command() {
  STUB_UP_ERROR='port is already allocated' run_install
  assert_contains "FESS_HTTP_PORT=9080 bash $ROOT/install.sh --force"
}

test_files_empty_name() {
  run_install --files ''
  assert_status 1
  assert_contains '--files'
  assert_not_called 'compose up'
}

test_old_oom_flag_of_a_running_container() {
  export STUB_EXISTING='id1 running true 0 healthy'
  export STUB_STATE_search01='id1 running true 0 healthy' STUB_STATE_fess01='id1 running true 0 healthy'
  run_install
  assert_status 0
}

# ---------------------------------------------------------------- runner

main() {
  # Nothing of the caller's settings reaches the tests.
  unset OPENAI_API_KEY GEMINI_API_KEY "${!FESS_@}"
  local -a names=()
  local name passed=0 failed=0
  if [ $# -gt 0 ]; then
    names=("$@")
  else
    while read -r name; do
      names+=("${name#test_}")
    done < <(declare -F | awk '{print $3}' | grep '^test_')
  fi
  for name in "${names[@]}"; do
    if (
      T="$(mktemp -d)"
      FAILED=0
      "test_$name"
      rm -rf "$T"
      exit "$FAILED"
    ); then
      passed=$((passed + 1))
    else
      echo "FAIL $name"
      failed=$((failed + 1))
    fi
  done
  echo "$passed passed, $failed failed"
  [ "$failed" -eq 0 ]
}

main "$@"
