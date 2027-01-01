#!/bin/bash

plugin_dir=/usr/share/fess/app/WEB-INF/plugin

print_log() {
  log_level=$1
  message=$2
  echo '{"@timestamp":"'$(date -u "+%Y-%m-%dT%H:%M:%S.%3NZ")'","log.level": "'${log_level}'","message":"'"${message}"'", "ecs.version": "1.2.0","service.name":"fess","event.dataset":"app","process.thread.name":"bootstrap","log.logger":"run.sh"}'
}

# Escape \ & and | in a value, the characters that are special in the replacement text of
# the s||| commands below, so that sed writes the value exactly as given.
sed_escape() {
  printf '%s' "$1" | sed -e 's/[\\&|]/\\&/g'
}

if [[ "x${FESS_DICTIONARY_PATH}" != "x" ]] ; then
  sed -i -e "s|^FESS_DICTIONARY_PATH=.*|FESS_DICTIONARY_PATH=$(sed_escape "${FESS_DICTIONARY_PATH}")|" /etc/sysconfig/fess
fi

if [[ "x${FESS_PORT}" != "x" ]] ; then
  sed -i -e "s|^FESS_PORT=.*|FESS_PORT=$(sed_escape "${FESS_PORT}")|" /etc/sysconfig/fess
fi

if [[ "x${FESS_HEAP_SIZE}" != "x" ]] ; then
  sed -i -e "s|^FESS_HEAP_SIZE=.*|FESS_HEAP_SIZE=$(sed_escape "${FESS_HEAP_SIZE}")|" /etc/sysconfig/fess
elif [[ "x${FESS_MIN_MEM}${FESS_MAX_MEM}" != "x" ]] ; then
  # The packaged defaults file pins FESS_HEAP_SIZE and bin/fess.in.sh lets it
  # win over FESS_MIN_MEM/FESS_MAX_MEM. Clear it so the pair is honored; the
  # pair itself already reaches the JVM through the environment.
  sed -i -e "s|^FESS_HEAP_SIZE=.*|FESS_HEAP_SIZE=|" /etc/sysconfig/fess
fi

if [[ "x${SEARCH_ENGINE_HTTP_URL}" != "x" ]] ; then
  sed -i -e "s|^SEARCH_ENGINE_HTTP_URL=.*|SEARCH_ENGINE_HTTP_URL=$(sed_escape "${SEARCH_ENGINE_HTTP_URL}")|" /etc/sysconfig/fess
elif [[ "x${ES_HTTP_URL}" != "x" ]] ; then
  print_log WARN "ES_HTTP_URL is deprecated."
  sed -i -e "s|^SEARCH_ENGINE_HTTP_URL=.*|SEARCH_ENGINE_HTTP_URL=$(sed_escape "${ES_HTTP_URL}")|" /etc/sysconfig/fess
else
  SEARCH_ENGINE_HTTP_URL=http://localhost:9200
fi

if [[ "x${SEARCH_ENGINE_TYPE}" != "x" ]] ; then
  FESS_JAVA_OPTS="${FESS_JAVA_OPTS} -Dfess.config.search_engine.type=${SEARCH_ENGINE_TYPE}"
elif [[ "x${ES_TYPE}" != "x" ]] ; then
  print_log WARN "ES_TYPE is deprecated."
  FESS_JAVA_OPTS="${FESS_JAVA_OPTS} -Dfess.config.search_engine.type=${ES_TYPE}"
fi

if [[ "x${SEARCH_ENGINE_USERNAME}" != "x" ]] ; then
  FESS_JAVA_OPTS="${FESS_JAVA_OPTS} -Dfess.config.search_engine.username=${SEARCH_ENGINE_USERNAME}"
elif [[ "x${ES_USERNAME}" != "x" ]] ; then
  print_log WARN "ES_USERNAME is deprecated."
  FESS_JAVA_OPTS="${FESS_JAVA_OPTS} -Dfess.config.search_engine.username=${ES_USERNAME}"
fi

if [[ "x${SEARCH_ENGINE_PASSWORD}" != "x" ]] ; then
  export FESS_CONFIG_SEARCH_ENGINE_PASSWORD="${SEARCH_ENGINE_PASSWORD}"
elif [[ "x${ES_PASSWORD}" != "x" ]] ; then
  print_log WARN "ES_PASSWORD is deprecated."
  export FESS_CONFIG_SEARCH_ENGINE_PASSWORD="${ES_PASSWORD}"
fi
# Fess reads the FESS_CONFIG_ variable only. Keep the original names out of the environment of
# the Fess process, where the System Info page would list the password in cleartext.
unset SEARCH_ENGINE_PASSWORD ES_PASSWORD

if [[ "x${FESS_JAVA_OPTS}" != "x" ]] ; then
  echo "FESS_JAVA_OPTS=\"${FESS_JAVA_OPTS}\"" >> /etc/sysconfig/fess
fi

# Fess does not read JAVA_OPTS and bin/fess.in.sh warns about it, but the init script discards
# that output, so say it here. The value is left out, as it may hold a password.
if [[ "x${JAVA_OPTS}" != "x" ]] ; then
  print_log WARN "ignoring JAVA_OPTS; pass JVM parameters via FESS_JAVA_OPTS"
fi

if [[ "x${PING_RETRIES}" = "x" ]] ; then
  PING_RETRIES=5
fi

# Fess has not answered yet while it is still starting, and on a loaded host that
# takes longer than a running instance ever goes unanswered. Counting those
# probes against PING_RETRIES let the supervisor kill a container that was only
# slow to come up.
if [[ "x${PING_STARTUP_RETRIES}" = "x" ]] ; then
  PING_STARTUP_RETRIES=10
fi

if [[ "x${PING_INTERVAL}" = "x" ]] ; then
  PING_INTERVAL=60
fi

download_plugin() {
  plugin_id=$1
  plugin_name=$(echo ${plugin_id} | sed -e "s/:.*//")
  plugin_version=$(echo ${plugin_id} | sed -e "s/.*://")
  # The prefixes Fess itself loads, which is PluginHelper.ArtifactType. fess-sso- and
  # fess-storage- arrived in 15.9, when the SSO authenticators and the S3 and GCS storage
  # backends left the war; fess-crawler- too, when the Playwright crawler became the
  # fess-crawler-playwright plugin. fess-thumbnail- was missing before that. Keep the
  # message below in step with this list. fess-theme- went away in 15.9 with the JSP
  # theme plugin type.
  if [[ ${plugin_name} == fess-ds-* ]] \
    || [[ ${plugin_name} == fess-ingest-* ]] \
    || [[ ${plugin_name} == fess-script-* ]] \
    || [[ ${plugin_name} == fess-llm-* ]] \
    || [[ ${plugin_name} == fess-webapp-* ]] \
    || [[ ${plugin_name} == fess-sso-* ]] \
    || [[ ${plugin_name} == fess-storage-* ]] \
    || [[ ${plugin_name} == fess-thumbnail-* ]] \
    || [[ ${plugin_name} == fess-crawler-* ]] \
    ; then
    if [[ ${plugin_id} != *:?* ]] ; then
      print_log ERROR "No version for plugin ${plugin_name} in FESS_PLUGINS. Expected <name>:<version>. Skipping it."
      return
    fi
    plugin_file="${plugin_name}-${plugin_version}.jar"
    if [[ ${plugin_version} == *-SNAPSHOT ]] ; then
      metadata_file="${temp_dir}/maven-metadata.$$"
      metadata_url="https://maven.codelibs.org/snapshot/org/codelibs/fess/${plugin_name}/${plugin_version}/maven-metadata.xml"
      if ! curl -fs -o "${metadata_file}" "${metadata_url}" ; then
        print_log ERROR "Failed to download from ${metadata_url}."
        return
      fi
      version_timestamp=$(cat ${metadata_file} | grep "<timestamp>" | head -n1 | sed -e "s,.*timestamp>\(.*\)</timestamp.*,\1,")
      version_buildnum=$(cat ${metadata_file} | grep "<buildNumber>" | head -n1 | sed -e "s,.*buildNumber>\(.*\)</buildNumber.*,\1,")
      rm -f ${metadata_file}
      plugin_file=$(echo ${plugin_file} | sed -e "s/SNAPSHOT/${version_timestamp}-${version_buildnum}/")
      plugin_url="https://maven.codelibs.org/snapshot/org/codelibs/fess/${plugin_name}/${plugin_version}/${plugin_file}"
    else
      plugin_url="https://maven.codelibs.org/release/org/codelibs/fess/${plugin_name}/${plugin_version}/${plugin_file}"
    fi
    print_log INFO "Downloading from ${plugin_url}"
    if ! curl -fs -o "${temp_dir}/${plugin_file}" "${plugin_url}" > /dev/null; then
      print_log ERROR "Failed to download ${plugin_file}."
      return
    fi
    if ! curl -fs -o "${temp_dir}/${plugin_file}.sha1" "${plugin_url}.sha1" > /dev/null; then
      print_log ERROR "Failed to download ${plugin_file}.sha1."
      return
    fi
    if ! echo "$(cat "${temp_dir}/${plugin_file}.sha1") ${temp_dir}/${plugin_file}" | sha1sum -c > /dev/null ; then
      print_log ERROR "Invalid checksum for ${plugin_file}."
      return
    fi
    print_log INFO "Installing ${plugin_file}"
    rm -f "${temp_dir}/${plugin_file}.sha1"
    # The plugin directory belongs to the fess user, so write into it as that user.
    if ! su -s /bin/sh -c 'umask 022 && cat > "$0.tmp" && mv -f "$0.tmp" "$0"' fess \
        "${plugin_dir}/${plugin_file}" < "${temp_dir}/${plugin_file}" ; then
      print_log ERROR "Failed to install ${plugin_file}. Check that the fess user can write to ${plugin_dir}."
      return
    fi
    # The plugin directory can outlive the container, and Fess loads every jar in it: remove the
    # other versions of this plugin. A version starts with a digit, which keeps
    # fess-webapp-mcp from taking fess-webapp-mcp-client with it.
    local old_file
    for old_file in "${plugin_dir}/${plugin_name}"-[0-9]*.jar ; do
      if [[ "${old_file}" != "${plugin_dir}/${plugin_file}" && -e "${old_file}" ]] ; then
        print_log INFO "Removing ${old_file##*/}"
        su -s /bin/sh -c 'rm -f "$0"' fess "${old_file}" || print_log ERROR "Failed to remove ${old_file##*/}."
      fi
    done
  else
    print_log ERROR "Unrecognized plugin ${plugin_id} in FESS_PLUGINS. Expected <name>:<version>, where <name> starts with fess-crawler-, fess-ds-, fess-ingest-, fess-llm-, fess-script-, fess-sso-, fess-storage-, fess-thumbnail- or fess-webapp-. Skipping it."
  fi
}

# Fess writes into these directories as the fess user. A volume or host directory mounted there
# that the user cannot write stops Fess from starting, or from writing some of its logs, and
# docker logs does not always say why. The owner of the directory is left as it is.
check_writable() {
  for dir in "$@" ; do
    if [[ -d "${dir}" ]] && ! su -s /bin/sh -c 'test -w "$0" && test -x "$0"' fess "${dir}" ; then
      print_log WARN "${dir} is not writable by the fess user (uid 1001). Give that user write access to it."
    fi
  done
}

start_fess() {
  . /etc/init.d/functions
  rm -f /usr/bin/java
  ln -s "${JAVA_HOME}/bin/java" /usr/bin/java
  # /var/log/fess belongs to the fess user, and this script runs as root. Change the owner of
  # a file only when it is not a link to something else.
  for log_name in fess-crawler fess-llm fess-suggest fess-thumbnail fess-urls audit fess ; do
    log_file="/var/log/fess/${log_name}.log"
    if [[ -L "${log_file}" ]] || [[ -f "${log_file}" && $(stat -c %h "${log_file}") -gt 1 ]] ; then
      print_log WARN "${log_file} is a link. Its owner is not changed."
      continue
    fi
    touch "${log_file}"
    chown fess:fess "${log_file}"
  done
  # Following the logs does not need root.
  su -s /bin/sh -c "exec tail -qF /var/log/fess/fess-crawler.log /var/log/fess/fess-llm.log /var/log/fess/fess-suggest.log /var/log/fess/fess-thumbnail.log /var/log/fess/fess.log /var/log/fess/audit.log" fess 2>/dev/null &
  print_log INFO "Starting Fess service."
  /etc/init.d/fess start > /dev/null 2>&1
}

# True while the Fess JVM is alive. /etc/init.d/fess starts it as a daemon, so it is not
# a child of this script and is looked up by its main class instead.
fess_running() {
  pgrep -u fess -f org.codelibs.fess.FessBoot > /dev/null
}

# Stop Fess and exit when the container is asked to stop. This script is PID 1, which has no
# default action for SIGTERM, so without a handler `docker stop` waits out its timeout and
# kills the JVM with SIGKILL. A shell runs a trap only between commands, which is why
# wait_interval sleeps in the background and waits for it. 143 is the status of a process
# ended by SIGTERM.
stop_fess() {
  trap '' TERM INT
  print_log INFO "Stopping Fess service."
  # The Fess daemon belongs to the fess user. Root without CAP_KILL cannot signal it, so
  # /etc/init.d/fess stop would fail and leave Fess running. So send the signal here, as the fess
  # user when root may not, and remove the PID file as the init script would.
  fess_pid=$(pgrep -o -u fess -f org.codelibs.fess.FessBoot)
  kill -TERM "${fess_pid}" 2> /dev/null || su -s /bin/sh -c "kill -TERM ${fess_pid}" fess 2> /dev/null
  while fess_running ; do
    sleep 1
  done
  rm -f /var/run/fess/fess.pid
  exit 143
}

# Sleep for PING_INTERVAL seconds, one second at a time, and leave as soon as the Fess
# process is gone. Fess stops itself when the web application cannot start or the port
# cannot be opened, and waiting for the health probes to run out would keep a dead
# container up for minutes.
wait_interval() {
  for ((i = 0; i < PING_INTERVAL; i++)) ; do
    sleep 1 &
    wait $!
    if ! fess_running ; then
      print_log ERROR "The Fess process has exited."
      exit 1
    fi
  done
}

wait_app() {
  # Same variables Fess itself uses to bind the connector, so the supervisor
  # follows a relocated port or context path. A bare "/" context path is the
  # Fess default and must not become a double slash.
  ping_url="http://localhost:${FESS_PORT:-8080}${FESS_CONTEXT_PATH%/}/api/v2/health"
  error_count=0
  started=false
  while true ; do
    status=$(curl -w '%{http_code}\n' -s --max-time 10 -o /dev/null "${ping_url}")
    if [[ x"${status}" = x200 ]] ; then
      started=true
      error_count=0
    else
      error_count=$((error_count + 1))
      if [[ "${started}" = "true" ]] ; then
        retries=${PING_RETRIES}
      else
        retries=${PING_STARTUP_RETRIES}
      fi
      if [[ ${error_count} -ge ${retries} ]] ; then
        if [[ "${started}" = "true" ]] ; then
          print_log ERROR "Fess is not available."
        else
          print_log ERROR "Fess did not start within ${PING_STARTUP_RETRIES} health probes."
        fi
        exit 1
      fi
    fi
    wait_interval
  done
}

if [[ "x${FESS_PLUGINS}" != "x" ]] ; then
  # Download into a new directory that only root can use.
  if temp_dir=$(mktemp -d) ; then
    for plugin_id in $FESS_PLUGINS ; do
      download_plugin $(echo ${plugin_id} | sed -e "s,/,,g")
    done
    rm -rf "${temp_dir}"
  else
    print_log ERROR "Failed to create a temporary directory. No plugin of FESS_PLUGINS is installed."
  fi
fi

check_writable /var/lib/fess /var/log/fess

start_fess
trap stop_fess TERM INT

if [[ "x${RUN_SHELL}" = "xtrue" ]] ; then
  /bin/bash
else
  wait_app
fi
