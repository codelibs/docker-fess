# The Java runtime is the Temurin JRE from the Adoptium release, downloaded and verified in the
# "jre" stage and copied onto a bare Alpine, so curl stays out of the final image. To move to a
# newer runtime, change TEMURIN_VERSION below; the Alpine release is ALPINE_VERSION.
# classes_nocoops.jsa is left out: it is the class data sharing archive the JVM maps only when the
# heap is above 32 GB and compressed oops are off, and such a heap starts without class data sharing
# and without a warning. classes.jsa, which every smaller heap maps, stays.
ARG ALPINE_VERSION=3.24

FROM alpine:${ALPINE_VERSION} AS jre

# Temurin release as <version>+<build>, from https://github.com/adoptium/temurin21-binaries/releases
# (the repository name carries the feature release, which is read from this value).
ARG TEMURIN_VERSION=21.0.13.1+2

RUN set -eux; \
    apk add --no-cache curl; \
    case "$(uname -m)" in \
      x86_64) arch=x64 ;; \
      aarch64) arch=aarch64 ;; \
      *) echo "Unsupported architecture: $(uname -m)"; exit 1 ;; \
    esac; \
    major="${TEMURIN_VERSION%%.*}"; \
    file="OpenJDK${major}U-jre_${arch}_alpine-linux_hotspot_$(echo "${TEMURIN_VERSION}" | tr + _).tar.gz"; \
    url="https://github.com/adoptium/temurin${major}-binaries/releases/download/jdk-$(echo "${TEMURIN_VERSION}" | sed 's/+/%2B/')/${file}"; \
    cd /tmp; \
    curl -fsSL --retry 3 -O "${url}"; \
    # The checksum is the one published beside the archive, in `sha256sum` format.
    curl -fsSL --retry 3 "${url}.sha256.txt" | sha256sum -c -; \
    mkdir -p /opt/java/openjdk; \
    tar -xzf "${file}" -C /opt/java/openjdk --strip-components=1 --no-same-owner; \
    rm -f "${file}" /opt/java/openjdk/lib/server/classes_nocoops.jsa; \
    /opt/java/openjdk/bin/java --version

FROM alpine:${ALPINE_VERSION}

# Metadata labels for better container management
LABEL maintainer="CodeLibs" \
      org.opencontainers.image.title="Fess" \
      org.opencontainers.image.description="Enterprise search server powered by OpenSearch" \
      org.opencontainers.image.url="https://fess.codelibs.org/" \
      org.opencontainers.image.source="https://github.com/codelibs/docker-fess" \
      org.opencontainers.image.vendor="CodeLibs" \
      org.opencontainers.image.licenses="Apache-2.0"

# The Java and locale environment
ENV JAVA_HOME=/opt/java/openjdk \
    PATH="/opt/java/openjdk/bin:${PATH}" \
    LANG=en_US.UTF-8 \
    LANGUAGE=en_US:en \
    LC_ALL=en_US.UTF-8

COPY --from=jre /opt/java/openjdk /opt/java/openjdk

# Set environment variable for Fess application type
ENV FESS_APP_TYPE=docker

# Set Fess version as a build argument
ARG FESS_VERSION=15.11.0-SNAPSHOT
# The SHA-256 of the Fess zip package, as shown beside the release asset on GitHub. A release
# has to set it. A snapshot is rebuilt all the time and is not compared.
ARG FESS_SHA256=""

# The version of Fess. Without this label an image keeps the one of its base image, which on
# Ubuntu is the Ubuntu release.
LABEL org.opencontainers.image.version="${FESS_VERSION}"

# This ARG is used to bust the cache when needed
ARG CACHEBUST=1

# Combine RUN instructions to reduce image layers and size
RUN set -x && \
    # 1. Install minimal dependencies (including unzip for extraction and zip for the zstd-jni
    #    step, both removed in step 5). fontconfig, ttf-dejavu and tzdata are what Java needs
    #    for font handling and zone data.
    apk add --no-cache \
        bash \
        curl \
        coreutils \
        fontconfig \
        ttf-dejavu \
        tzdata \
        unzip \
        zip && \
    # 2. Create a dedicated user and group for Fess
    addgroup -g 1001 fess && \
    adduser -u 1001 -G fess -S -h /var/lib/fess fess && \
    # 3. Download and verify Fess package (zip version)
    curl -LfsSo /tmp/fess-${FESS_VERSION}.zip \
      https://fess.codelibs.org/snapshot/fess-${FESS_VERSION}.zip && \
    # Verify download by checking file size is reasonable (>10MB for a valid Fess distribution)
    [ $(stat -c%s /tmp/fess-${FESS_VERSION}.zip) -gt 10485760 ] || (echo "Downloaded file too small, likely corrupted" && exit 1) && \
    case "${FESS_VERSION}" in \
      *-SNAPSHOT) ;; \
      *) : "${FESS_SHA256:?FESS_SHA256 is required to build a release}" && \
         echo "${FESS_SHA256}  /tmp/fess-${FESS_VERSION}.zip" | sha256sum -c - ;; \
    esac && \
    # 4. Extract Fess archive
    unzip -q /tmp/fess-${FESS_VERSION}.zip -d /opt && \
    mv /opt/fess-${FESS_VERSION} /usr/share/fess && \
    rm -f /tmp/fess-${FESS_VERSION}.zip && \
    #    zstd-jni, which extracts .zst and .tar.zst files, is the one jar in the distribution with
    #    native code. It bundles its library for 17 OS and architecture combinations and loads
    #    linux/<os.arch> on Linux, musl included, so only that one is kept, which cuts the jar
    #    from 6.5 MB to about 0.4 MB. os.arch is read from the java this image runs, with perf data
    #    off so that it leaves no /tmp/hsperfdata_root behind, and the build fails if the jar has
    #    no library for it rather than leaving an image that cannot extract those files.
    arch=$("${JAVA_HOME}/bin/java" -XX:-UsePerfData -XshowSettings:properties -version 2>&1 | sed -n 's/^ *os\.arch = //p') && \
    jar=$(ls /usr/share/fess/app/WEB-INF/lib/zstd-jni-*.jar) && \
    zip -sf "${jar}" | grep -q "^ *linux/${arch}/libzstd-jni-.*\.so$" || (echo "zstd-jni has no native library for linux/${arch}" && exit 1) && \
    zip -q -d "${jar}" '*.so' '*.dylib' '*.dll' -x "linux/${arch}/*" && \
    # 5. Remove unzip and zip after use to keep image minimal
    apk del --no-cache unzip zip && \
    # 6. Create necessary directories
    mkdir -p /etc/default /etc/fess /opt/fess /var/tmp/fess /var/log/fess /var/lib/fess && \
    # 7. Uncomment logging configurations in log4j2.xml files for console output
    for f in $(find /usr/share/fess/app/WEB-INF/ -type f | grep log4j2.xml) ; do \
      sed -i 's/[^\t]*<!-- //' $f; sed -i 's/\/> -->/\/>/' $f; done  && \
    # 8. Configure Fess to load custom configurations from /opt/fess
    sed -i -e 's#FESS_CLASSPATH="$FESS_CONF_PATH:$FESS_CLASSPATH"#FESS_CLASSPATH="$FESS_OVERRIDE_CONF_PATH:$FESS_CONF_PATH:$FESS_CLASSPATH"#g' /usr/share/fess/bin/fess && \
    # 9. Create /etc/default/fess. These are container defaults only: each entry
    #    keeps a value already present in the environment, so every one of them
    #    can be overridden with `docker run -e` / compose `environment:`.
    echo 'export FESS_CONF_PATH="${FESS_CONF_PATH:-/etc/fess}"' >> /etc/default/fess && \
    echo 'export FESS_OVERRIDE_CONF_PATH="${FESS_OVERRIDE_CONF_PATH:-/opt/fess}"' >> /etc/default/fess && \
    echo 'export FESS_TEMP_PATH="${FESS_TEMP_PATH:-/var/tmp/fess}"' >> /etc/default/fess && \
    echo 'export FESS_LOG_PATH="${FESS_LOG_PATH:-/var/log/fess}"' >> /etc/default/fess && \
    echo 'export FESS_VAR_PATH="${FESS_VAR_PATH:-/var/lib/fess}"' >> /etc/default/fess && \
    echo 'export FESS_PORT="${FESS_PORT:-8080}"' >> /etc/default/fess && \
    #    bin/fess.in.sh lets FESS_HEAP_SIZE override FESS_MIN_MEM/FESS_MAX_MEM,
    #    so the heap default is only applied when neither of the pair is given.
    echo 'if [ -z "${FESS_MIN_MEM}${FESS_MAX_MEM}" ] ; then export FESS_HEAP_SIZE="${FESS_HEAP_SIZE:-512m}" ; fi' >> /etc/default/fess && \
    echo 'export FESS_DICTIONARY_PATH="${FESS_DICTIONARY_PATH:-/var/lib/opensearch/config/}"' >> /etc/default/fess && \
    echo 'export SEARCH_ENGINE_HTTP_URL="${SEARCH_ENGINE_HTTP_URL:-http://localhost:9200}"' >> /etc/default/fess && \
    # 10. Create and copy configuration files
    touch /etc/fess/system.properties && \
    mv /usr/share/fess/lib/classes/tomcat_config.properties \
       /usr/share/fess/lib/classes/logging.properties \
       /usr/share/fess/app/WEB-INF/classes/fess_config.properties \
       /usr/share/fess/app/WEB-INF/classes/fess_env_*.properties \
       /etc/fess && \
    # 11. Install the plugins that carry what the distribution used to bundle. 15.9 moved the
    #     Groovy script engine, the S3 and GCS storage backends and the four SSO authenticators
    #     out of the war, so leaving them out would drop behaviour the 15.8 image had: a data
    #     store, job or crawler script with no script_type still resolves to groovy, and s3:,
    #     gcs: and every sso.type would stop working. Every plugin names its own version
    #     rather than letting bin/fess-setup pick one, so that the image can be rebuilt from
    #     the jars it was built with: the plugins of a Fess line are released separately, so
    #     one shared version would be wrong as soon as one of them ships a fix of its own.
    #     A -SNAPSHOT still resolves to the latest timestamped build of that line. Every jar
    #     is checked against the SHA-1 the repository publishes, and a version that cannot be
    #     resolved fails the build instead of leaving the image short.
    /usr/share/fess/bin/fess-setup install plugin \
      fess-script-groovy:15.11.0-SNAPSHOT \
      fess-storage-gcs:15.11.0-SNAPSHOT \
      fess-storage-s3:15.11.0-SNAPSHOT \
      fess-sso-saml:15.11.0-SNAPSHOT \
      fess-sso-spnego:15.11.0-SNAPSHOT \
      fess-sso-entraid:15.11.0-SNAPSHOT \
      fess-sso-oidc:15.11.0-SNAPSHOT && \
    # 12. Set proper ownership for all Fess-related directories and files
    chown -R fess:fess /usr/share/fess /etc/default/fess /etc/fess /opt/fess /var/tmp/fess /var/log/fess /var/lib/fess

# Set working directory
WORKDIR /usr/share/fess

# Expose Fess port
EXPOSE 8080

# Copy the startup script into the container and set permissions
COPY run.sh /usr/share/fess/run.sh
# Keep the directory of the entrypoint to root, as on the al2023 images. The fess group can
# still create files in it.
RUN chmod +x /usr/share/fess/run.sh && \
    chown root:fess /usr/share/fess && \
    chmod 1775 /usr/share/fess

# Add health check to monitor container health
HEALTHCHECK --interval=30s --timeout=10s --start-period=120s --retries=3 \
    CMD curl -f "http://localhost:${FESS_PORT:-8080}${FESS_CONTEXT_PATH%/}/api/v2/health" || exit 1

# The entrypoint script `run.sh` performs setup tasks that require root.
# Therefore, the container must be started as root.
# The script itself is responsible for starting the Fess process.
USER root
ENTRYPOINT ["/usr/share/fess/run.sh"]
