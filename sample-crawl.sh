#!/usr/bin/env bash
#
# Optional: index a few files that ship inside the Fess image, so that the first search returns results.
#
# It creates one File System crawl configuration through the Fess Admin API and starts the
# "Default Crawler" job. Nothing is fetched from the internet: the crawler reads only
#   /usr/share/fess/README.md, NOTICE, LICENSE and openapi/README.md
# inside the Fess container (four explicit paths, depth 0, at most 10 accesses, one thread).
#
# The Admin API needs an access token, which the script does not create for you:
#   1. Sign in to the admin console as "admin" (after install.sh, with the password it printed). If the
#      password is still "admin", set a new one; Fess 15.10 and later ask for it at the first sign-in.
#   2. System > Access Token > Create New, permission {role}admin-api, then copy the token.
#   3. Run:  FESS_ACCESS_TOKEN=<token> bash sample-crawl.sh
# Delete the token in the admin console when you no longer need it.
#
# Environment:
#   FESS_ACCESS_TOKEN  Required. Sent in the Authorization header from stdin, never in the arguments.
#   FESS_URL           Fess base URL (default: http://localhost:8080).
#   FESS_WAIT_TIMEOUT  Seconds to wait for the first hit (default: 180).
#
# Note: the "Default Crawler" job crawls every enabled crawl configuration, not only this one.
#
set -euo pipefail

readonly CONFIG_NAME="Sample: files bundled in the Fess image"

die() {
  printf 'ERROR: %s\n' "$*" >&2
  exit 1
}

main() {
  [ -n "${FESS_ACCESS_TOKEN:-}" ] || die "Set FESS_ACCESS_TOKEN to an access token with the {role}admin-api permission (see the top of this file)."
  command -v curl >/dev/null 2>&1 || die "curl was not found."
  local url="${FESS_URL:-http://localhost:8080}" timeout="${FESS_WAIT_TIMEOUT:-180}"
  url="${url%/}"
  [[ "$timeout" =~ ^[0-9]+$ ]] || die "FESS_WAIT_TIMEOUT must be a number of seconds."

  # The token goes to curl on stdin as a config line, so that it is not visible in the process list.
  api() {
    local method="$1" path="$2" body="${3:-}" out
    [ -n "$body" ] || body='{}'
    out="$(printf 'header = "Authorization: Bearer %s"\n' "$FESS_ACCESS_TOKEN" |
      curl -sS --max-time 30 -K - -X "$method" -H 'Content-Type: application/json' -d "$body" "$url$path")" ||
      die "Could not reach $url$path"
    printf '%s' "$out"
  }

  local listing
  listing="$(api PUT /api/admin/fileconfig/settings)"
  [[ "$listing" == *'"status":0'* ]] || die "The Admin API refused the request. Check FESS_ACCESS_TOKEN and its {role}admin-api permission. Response: $listing"

  if [[ "$listing" == *"\"name\":\"$CONFIG_NAME\""* ]]; then
    echo "The crawl configuration '$CONFIG_NAME' already exists; not creating it again."
  else
    local created
    created="$(api POST /api/admin/fileconfig/setting '{"name":"'"$CONFIG_NAME"'","paths":"file:/usr/share/fess/README.md\nfile:/usr/share/fess/NOTICE\nfile:/usr/share/fess/LICENSE\nfile:/usr/share/fess/openapi/README.md","depth":0,"max_access_count":10,"num_of_thread":1,"interval_time":0,"boost":1.0,"available":"true","sort_order":0,"permissions":"{role}guest"}')"
    [[ "$created" == *'"created":true'* ]] || die "Could not create the crawl configuration. Response: $created"
    echo "Created the crawl configuration '$CONFIG_NAME'."
  fi

  local started
  started="$(api PUT /api/admin/scheduler/default_crawler/start)"
  if [[ "$started" == *'"status":0'* ]]; then
    echo "Started the Default Crawler job."
  else
    echo "Could not start the Default Crawler job (it may be running already): $started"
  fi
  echo "Waiting up to ${timeout}s for the first hit."

  local waited=0 hits
  while ((waited < timeout)); do
    hits="$(curl -fsS --max-time 10 "$url/api/v2/search?q=apache" 2>/dev/null | grep -o '"record_count":[0-9]*' | head -1 | cut -d: -f2 || true)"
    if [ -n "$hits" ] && ((hits > 0)); then
      echo "Search for 'apache' returned $hits documents: $url/search/?q=apache"
      return 0
    fi
    sleep 3
    waited=$((waited + 3))
  done
  die "No search hit after ${timeout}s. See the crawl log: docker compose logs fess01, or System > Crawling Info in the admin console."
}

main "$@"
