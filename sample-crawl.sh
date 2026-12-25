#!/usr/bin/env bash
#
# Optional: index something right after the installation, so that the first search returns results.
#
# By default it indexes a few files that ship inside the Fess image. With FESS_SAMPLE_URL it crawls
# web pages instead (see below); "install.sh --sample" uses that.
#
# It creates one crawl configuration through the Fess Admin API and starts the "Default Crawler"
# job. Without FESS_SAMPLE_URL that is a File System configuration and nothing is fetched from the
# internet: the crawler reads only
#   /usr/share/fess/README.md, NOTICE and LICENSE
# inside the Fess container (three explicit paths, depth 0, at most 10 accesses, one thread).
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
#   FESS_SAMPLE_URL    Optional. Create a Web crawl configuration that starts at this URL and follows
#                      only links below its directory (at most 50 accesses, one thread, one second
#                      between requests), instead of the bundled files. Crawl only sites you may crawl.
#   FESS_FILES         Optional, 1: create a File System crawl configuration for /data/files, the folder
#                      that "install.sh --files" mounts, instead of the bundled files.
#
# Note: the "Default Crawler" job crawls every enabled crawl configuration, not only this one.
#
set -euo pipefail

readonly CONFIG_NAME="Sample: files bundled in the Fess image"
readonly FILES_CONFIG_NAME="Files: folder added by install.sh"
readonly WEB_MAX_ACCESS=50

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

  # Creates the crawl configuration $2 of the kind $1 with the body $3, unless it exists.
  ensure_config() {
    local kind="$1" name="$2" body="$3" listing created
    # Only the configurations that match the name, so that it is found however many there are.
    listing="$(api PUT "/api/admin/$kind/settings" '{"name":"'"$name"'"}')"
    [[ "$listing" == *'"status":0'* ]] || die "The Admin API refused the request. Check FESS_ACCESS_TOKEN and its {role}admin-api permission. Response: $listing"
    if [[ "$listing" == *"\"name\":\"$name\""* ]]; then
      echo "The crawl configuration '$name' already exists; not creating it again."
    else
      created="$(api POST "/api/admin/$kind/setting" "$body")"
      [[ "$created" == *'"created":true'* ]] || die "Could not create the crawl configuration. Response: $created"
      echo "Created the crawl configuration '$name'."
    fi
  }

  local common='"num_of_thread":1,"boost":1.0,"available":"true","sort_order":0,"permissions":"{role}guest"'
  local site="${FESS_SAMPLE_URL:-}" files="${FESS_FILES:-0}" site_query="" files_query=""
  if [ -n "$site" ]; then
    # Only characters that need no escaping in JSON, so the value can be put into the body as it is.
    [[ "$site" =~ ^https?://[A-Za-z0-9._~:%-]+/[A-Za-z0-9._~%/-]*$ ]] || die "FESS_SAMPLE_URL must be an http(s) URL with a path and without a query."
    # Matches the documents of the start page's host. The query syntax does not take a path with "/".
    local host="${site#*://}"
    host="${host%%/*}"
    site_query="site:${host%%:*}"
    local name="Sample: web pages under ${site%/*}/"
    ensure_config webconfig "$name" '{"name":"'"$name"'","urls":"'"$site"'","included_urls":"'"${site%/*}"'/.*","max_access_count":'"$WEB_MAX_ACCESS"',"user_agent":"Mozilla/5.0 (compatible; Fess sample crawl; +https://fess.codelibs.org/)","interval_time":1000,'"$common"'}'
  fi
  if [ "$files" = 1 ]; then
    # The folder that "install.sh --files" mounts. Names that start with "." are skipped.
    files_query='url:file\:\/data\/files\/*'
    ensure_config fileconfig "$FILES_CONFIG_NAME" '{"name":"'"$FILES_CONFIG_NAME"'","paths":"file:/data/files/","excluded_paths":".*/\\..*","interval_time":0,'"$common"'}'
  fi
  if [ -z "$site_query$files_query" ]; then
    ensure_config fileconfig "$CONFIG_NAME" '{"name":"'"$CONFIG_NAME"'","paths":"file:/usr/share/fess/README.md\nfile:/usr/share/fess/NOTICE\nfile:/usr/share/fess/LICENSE","depth":0,"max_access_count":10,"interval_time":0,'"$common"'}'
  fi

  local started
  started="$(api PUT /api/admin/scheduler/default_crawler/start)"
  if [[ "$started" == *'"status":0'* ]]; then
    echo "Started the Default Crawler job."
  else
    echo "Could not start the Default Crawler job (it may be running already): $started"
  fi
  echo "Waiting up to ${timeout}s for the first hit."

  # Waits for the first document that the query $1 finds, and prints how many it found.
  first_hits() {
    local waited=0 hits
    while ((waited < timeout)); do
      hits="$(curl -fsS --max-time 10 -G --data-urlencode "q=$1" "$url/api/v2/search" 2>/dev/null | grep -o '"record_count":[0-9]*' | head -1 | cut -d: -f2 || true)"
      if [ -n "$hits" ] && ((hits > 0)); then
        printf '%s' "$hits"
        return 0
      fi
      sleep 3
      waited=$((waited + 3))
    done
    die "No search hit after ${timeout}s. See the crawl log: docker compose logs fess01, or System > Crawling Info in the admin console."
  }

  local found
  if [ -n "$site_query" ]; then
    found="$(first_hits "$site_query")"
    echo "The crawl has indexed its first $found documents and goes on for a while: $url/"
  fi
  if [ -n "$files_query" ]; then
    found="$(first_hits "$files_query")"
    echo "Your files are being indexed (documents so far: $found): $url/"
  fi
  if [ -z "$site_query$files_query" ]; then
    found="$(first_hits apache)"
    echo "Search for 'apache' returned $found documents: $url/search/?q=apache"
  fi
}

main "$@"
