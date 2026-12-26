# The Java runtime is the Azul Zulu JRE, downloaded and verified in the
# "jre" stage and copied onto a bare Ubuntu, so curl and the locales package stay out of the final
# image. To move to a newer runtime, change JRE_VERSION and ZULU_VERSION below; the Ubuntu release is
# UBUNTU_RELEASE. classes_nocoops.jsa is left out: it is the class data sharing archive the JVM
# maps only when the heap is above 32 GB and compressed oops are off, and such a heap starts
# without class data sharing and without a warning. classes.jsa, which every smaller heap maps,
# stays.
ARG UBUNTU_RELEASE=noble

FROM ubuntu:${UBUNTU_RELEASE} AS jre

# Azul Zulu JRE: JRE_VERSION is the OpenJDK version and build, ZULU_VERSION the Zulu release, which
# together name the archive zulu<ZULU_VERSION>-ca-jre<version>-linux_<arch>.tar.gz of
# https://cdn.azul.com/zulu/bin/. Zulu is used because it publishes the glibc aarch64 builds.
ARG JRE_VERSION=21.0.13.1+2
ARG ZULU_VERSION=21.54.201

# locales builds the compiled en_US.UTF-8 locale, whose archive is copied to the final image;
# without a UTF-8 locale Java falls back to ASCII for file names.
RUN set -eux; \
    apt-get update; \
    DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends ca-certificates curl locales; \
    echo "en_US.UTF-8 UTF-8" >> /etc/locale.gen; \
    locale-gen en_US.UTF-8; \
    case "$(dpkg --print-architecture)" in \
      amd64) arch=x64 ;; \
      arm64) arch=aarch64 ;; \
      *) echo "Unsupported architecture: $(dpkg --print-architecture)"; exit 1 ;; \
    esac; \
    jdk="${JRE_VERSION%%+*}"; \
    file="zulu${ZULU_VERSION}-ca-jre${jdk}-linux_${arch}.tar.gz"; \
    # The checksum is the one Azul publishes for the archive in its metadata API.
    sha256="$(curl -fsSL --retry 3 "https://api.azul.com/metadata/v1/zulu/packages/?java_version=${jdk}&os=linux&arch=${arch}&java_package_type=jre&archive_type=tar.gz&release_status=ga&availability_types=CA&page_size=100&include_fields=sha256_hash" | tr '{' '\n' | sed -n "s/.*\"name\":\"${file}\".*\"sha256_hash\":\"\([0-9a-f]\{64\}\)\".*/\1/p")"; \
    [ -n "${sha256}" ]; \
    cd /tmp; \
    curl -fsSL --retry 3 -O "https://cdn.azul.com/zulu/bin/${file}"; \
    echo "${sha256}  ${file}" | sha256sum -c -; \
    mkdir -p /opt/java/openjdk; \
    tar -xzf "${file}" -C /opt/java/openjdk --strip-components=1 --no-same-owner; \
    rm -f "${file}" /opt/java/openjdk/lib/server/classes_nocoops.jsa; \
    # The JDK trust store is rebuilt from the Ubuntu CA bundle: the Zulu one lacks about 50 roots that the
    # Temurin images of these lines trust (for example D-TRUST, Telekom Security, HARICA and Certum).
    # The certificates are stored unencrypted, as in the JDK's own cacerts, because the JVM opens the
    # trust store without a password and would otherwise see no certificate at all.
    rm -f /opt/java/openjdk/lib/security/cacerts; \
    for pem in /etc/ssl/certs/*.pem; do \
      /opt/java/openjdk/bin/keytool -J-Dkeystore.pkcs12.certProtectionAlgorithm=NONE \
        -importcert -noprompt -storetype PKCS12 \
        -keystore /opt/java/openjdk/lib/security/cacerts -storepass changeit \
        -alias "$(basename "${pem}" .pem | tr -c 'A-Za-z0-9._\n-' _)" < "${pem}" > /dev/null; \
    done; \
    /opt/java/openjdk/bin/java --version

FROM ubuntu:${UBUNTU_RELEASE}

# Metadata labels for better container management
LABEL maintainer="CodeLibs" \
      org.opencontainers.image.title="Fess" \
      org.opencontainers.image.description="Enterprise search server powered by OpenSearch" \
      org.opencontainers.image.url="https://fess.codelibs.org/" \
      org.opencontainers.image.source="https://github.com/codelibs/docker-fess" \
      org.opencontainers.image.vendor="CodeLibs" \
      org.opencontainers.image.licenses="Apache-2.0"

# The Java and locale environment. en_US.UTF-8 needs its compiled locale, so the 3 MB locale
# archive generated in the jre stage is copied along with the runtime instead of installing the
# locales package.
ENV JAVA_HOME=/opt/java/openjdk \
    PATH="/opt/java/openjdk/bin:${PATH}" \
    LANG=en_US.UTF-8 \
    LANGUAGE=en_US:en \
    LC_ALL=en_US.UTF-8

COPY --from=jre /opt/java/openjdk /opt/java/openjdk
COPY --from=jre /usr/lib/locale/locale-archive /usr/lib/locale/locale-archive

# Set environment variables for Fess application
ENV FESS_APP_TYPE=docker

# Set Fess version as a build argument
ARG FESS_VERSION=15.11.0-SNAPSHOT
# The SHA-256 of the Fess deb package, as shown beside the release asset on GitHub. A release
# has to set it. A snapshot is rebuilt all the time and is not compared.
ARG FESS_SHA256=""

# The version of Fess. Without this label an image keeps the one of its base image, which on
# Ubuntu is the Ubuntu release.
LABEL org.opencontainers.image.version="${FESS_VERSION}"

# This ARG is used to bust the cache when needed
ARG CACHEBUST=1

# Combine RUN instructions to reduce image layers and size
RUN set -x && \
    # 1. Update package list and install dependencies without recommended packages. The deb
    #    package depends on adduser, which the bare image does not have; ca-certificates is for
    #    curl, zip is for the zstd-jni step, which removes it again, and fontconfig and tzdata are
    #    what Java needs for font handling and zone data. The rest are the
    #    tools bin/generate-thumbnail calls.
    #    unoconv needs LibreOffice import filters for the formats it is asked to convert, and
    #    --no-install-recommends leaves those out: unoconv alone pulls libreoffice-core and
    #    libreoffice-common, which carry no document filter, so `unoconv -f pdf` on a .docx
    #    exits 6 without writing a PDF and every Office thumbnail fails. The thumbnail
    #    generator is registered for Word, Excel and PowerPoint documents (fess_thumbnail.xml),
    #    so the three matching filter packages are named here. They cost about 127 MB.
    apt-get update && \
    DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
        adduser \
        ca-certificates \
        curl \
        zip \
        fontconfig \
        tzdata \
        imagemagick \
        unoconv \
        libreoffice-writer \
        libreoffice-calc \
        libreoffice-impress \
        python3-setuptools \
        poppler-utils && \
    # 2. Create a dedicated user and group for Fess
    groupadd -g 1001 fess && \
    useradd -u 1001 -g fess --system --no-create-home --home /var/lib/fess fess && \
    # 3. Download and verify Fess package
    curl -LfsSo /tmp/fess-${FESS_VERSION}.deb \
      https://fess.codelibs.org/snapshot/fess-${FESS_VERSION}.deb && \
    # Verify download by checking file size is reasonable (>5MB for a valid Fess deb package)
    [ $(stat -c%s /tmp/fess-${FESS_VERSION}.deb) -gt 5242880 ] || (echo "Downloaded file too small, likely corrupted" && exit 1) && \
    case "${FESS_VERSION}" in \
      *-SNAPSHOT) ;; \
      *) : "${FESS_SHA256:?FESS_SHA256 is required to build a release}" && \
         echo "${FESS_SHA256}  /tmp/fess-${FESS_VERSION}.deb" | sha256sum -c - ;; \
    esac && \
    # 4. Install Fess from the deb package
    dpkg -i /tmp/fess-${FESS_VERSION}.deb && \
    rm -f /tmp/fess-${FESS_VERSION}.deb && \
    #    zstd-jni, which extracts .zst and .tar.zst files, is the one jar in the distribution with
    #    native code. It bundles its library for 17 OS and architecture combinations and loads
    #    linux/<os.arch> on Linux, so only that one is kept, which cuts the jar from 6.5 MB to
    #    about 0.4 MB. os.arch is read from the java this image runs, with perf data off so that it
    #    leaves no /tmp/hsperfdata_root behind, and the build fails if the jar has no library for
    #    it rather than leaving an image that cannot extract those files.
    #    zip rewrites the jar as root, so it is given back to fess:fess, the owner the package sets.
    arch=$("${JAVA_HOME}/bin/java" -XX:-UsePerfData -XshowSettings:properties -version 2>&1 | sed -n 's/^ *os\.arch = //p') && \
    jar=$(ls /usr/share/fess/app/WEB-INF/lib/zstd-jni-*.jar) && \
    zip -sf "${jar}" | grep -q "^ *linux/${arch}/libzstd-jni-.*\.so$" || (echo "zstd-jni has no native library for linux/${arch}" && exit 1) && \
    zip -q -d "${jar}" '*.so' '*.dylib' '*.dll' -x "linux/${arch}/*" && \
    chown fess:fess "${jar}" && \
    apt-get purge -y zip && \
    # 5. Uncomment logging configurations in log4j2.xml files for console output
    for f in $(find /usr/share/fess/app/WEB-INF/ -type f | grep log4j2.xml) ; do \
      sed -i 's/[^\t]*<!-- //' $f; sed -i 's/\/> -->/\/>/' $f; done  && \
    # 6. Create directory for custom configurations
    mkdir /opt/fess && \
    chown -R fess:fess /opt/fess && \
    # 7. Configure Fess to load custom configurations from /opt/fess
    sed -i -e 's#FESS_CLASSPATH="$FESS_CONF_PATH:$FESS_CLASSPATH"#FESS_CLASSPATH="$FESS_OVERRIDE_CONF_PATH:$FESS_CONF_PATH:$FESS_CLASSPATH"#g' /usr/share/fess/bin/fess && \
    # 8. Set Fess environment variables
    echo "export FESS_APP_TYPE=$FESS_APP_TYPE" >> /usr/share/fess/bin/fess.in.sh && \
    echo "export FESS_OVERRIDE_CONF_PATH=/opt/fess" >> /usr/share/fess/bin/fess.in.sh && \
    # 9. Install the plugins that carry what the distribution used to bundle. 15.9 moved the
    #    Groovy script engine, the S3 and GCS storage backends and the four SSO authenticators
    #    out of the war, so leaving them out would drop behaviour the 15.8 image had: a data
    #    store, job or crawler script with no script_type still resolves to groovy, and s3:,
    #    gcs: and every sso.type would stop working. Every plugin names its own version
    #    rather than letting bin/fess-setup pick one, so that the image can be rebuilt from
    #    the jars it was built with: the plugins of a Fess line are released separately, so
    #    one shared version would be wrong as soon as one of them ships a fix of its own.
    #    A -SNAPSHOT still resolves to the latest timestamped build of that line. Every jar
    #    is checked against the SHA-1 the repository publishes, and a version that cannot be
    #    resolved fails the build instead of leaving the image short.
    #    The package installs the tree as fess:fess, so the jars are chowned to match.
    /usr/share/fess/bin/fess-setup install plugin \
      fess-script-groovy:15.11.0-SNAPSHOT \
      fess-storage-gcs:15.11.0-SNAPSHOT \
      fess-storage-s3:15.11.0-SNAPSHOT \
      fess-sso-saml:15.11.0-SNAPSHOT \
      fess-sso-spnego:15.11.0-SNAPSHOT \
      fess-sso-entraid:15.11.0-SNAPSHOT \
      fess-sso-oidc:15.11.0-SNAPSHOT && \
    chown -R fess:fess /usr/share/fess/app/WEB-INF/plugin && \
    # 10. Clean up apt cache to reduce image size
    apt-get clean && \
    rm -rf /var/lib/apt/lists/*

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
