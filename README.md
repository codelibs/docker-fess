# Docker for Fess

[![License](https://img.shields.io/badge/License-Apache%202.0-blue.svg)](https://github.com/codelibs/docker-fess/blob/main/LICENSE)

> **Upgrading from an earlier version?** See [UPGRADING.md](UPGRADING.md).

Official Docker images and Docker Compose configurations for [Fess](https://fess.codelibs.org/), an open-source enterprise search server built on OpenSearch.

## About

Fess is an enterprise search server with a web-based administration UI, indexing web sites, file systems, and databases. It searches through OpenSearch, which runs as its own container here -- the compose files start both, so you do not have to install or operate OpenSearch by hand. For full documentation, see the [official Fess site](https://fess.codelibs.org/).

## Features

- Full-text search with faceted navigation, filtering, and suggestions
- Built-in crawlers for web pages, file systems, and databases
- Indexing for MS Office, PDF, HTML, XML, CSV, and 40+ other file formats
- Authentication and access control via LDAP, Active Directory, and SSO
- Web-based administration for crawlers, schedules, and dictionaries
- Distributed architecture with horizontal scaling

## Tech Stack

- **Search Engine**: OpenSearch 3.x
- **Application Server**: Apache Tomcat (embedded)
- **Runtime**: Java 21 (Eclipse Temurin on Alpine; Azul Zulu on Ubuntu; Amazon Corretto on Amazon Linux 2023)
- **Base Images**: Alpine Linux (production), Amazon Linux 2023, Ubuntu Noble, each also as a slim variant (see [Image Variants](#image-variants))
- **Containerization**: Docker & Docker Compose
- **Optional Services**: OpenSearch Dashboards, shelfgate object storage

## Quick Start

### Quick Install

`install.sh` downloads the Compose files of a released docker-fess version, starts Fess and OpenSearch, and waits until Fess answers. It runs on Linux (including WSL2) and macOS. You need Docker with the Compose plugin (2.24.4 or later), `curl`, and about 4 GB of memory for Docker. The script never uses `sudo` and installs nothing: when something is missing or not running, it says what is wrong and which commands fix it. On Linux, `vm.max_map_count` must be at least 262144 for OpenSearch. The script only reads it: if it is lower, the script prints the `sudo sysctl -w vm.max_map_count=262144` command for you to run and stops. It does not check the value where the containers run in a VM (Docker Desktop, and likewise Colima, Rancher Desktop or a Podman VM, which have not been verified); if OpenSearch exits at start there, see [Troubleshooting](#troubleshooting).

Download the script, read it, then run it:

```bash
curl -fsSLO https://github.com/codelibs/docker-fess/releases/latest/download/install.sh
less install.sh
bash install.sh
```

While it waits, it reports the progress. If Fess or OpenSearch stops, restarts or runs out of memory, the script shows the last log lines, says how to fix the cause when it recognizes it, and prints the command to run again. A new installation also stops before Fess starts when the disk that Docker uses is 90% full or more, because OpenSearch creates no index then.

When it finishes, Fess is at http://localhost:8080/ and the admin console at http://localhost:8080/admin/. The administrator account is `admin`. The script generates a random password for it, prints it at the end and stores it as `FESS_INITIAL_PASSWORD` in `fess-docker/.env` (mode 600). Anyone who can read that file, or run `docker inspect` on the Fess container, can see the password, so change it in Fess if others have that access.

Fess reads this password only when it creates its user data. Running the script again with `--force` keeps the stored password. If the OpenSearch data volume of the project already exists and there is no stored password (for example, the directory was deleted without `docker compose down -v`), the script sets no password, and the one set before stays.

A new installation also gets a random cipher key, stored as `FESS_CIPHER_KEY` in the same `.env` file. Fess encrypts the passwords it saves with it, such as those of crawl configurations, and needs it at every start. Keep `.env` as long as the data: without the same key those values cannot be read, and another Fess that uses the same OpenSearch needs the same key. Running the script again with `--force` keeps the key. If the data volume already exists and `.env` has no key, the script sets none.

Once you have read the script, `curl -fsSL https://github.com/codelibs/docker-fess/releases/latest/download/install.sh | bash` does the same in one step. To have something to search right away, add `--sample`:

```bash
curl -fsSL https://github.com/codelibs/docker-fess/releases/latest/download/install.sh | bash -s -- --sample
```

The script comes from the latest release, and the Compose files and images it uses are pinned to a released tag (`v15.10.0` by default, never `main` or `latest`). With `--sample` or `--files`, a downloaded `install.sh` also fetches `sample-crawl.sh` of the same release and runs it.

The files go into a new `fess-docker` directory. The script refuses a directory that already exists; `--force` reuses one only if it is empty or holds an earlier install of this script (it has a `compose-install.yaml`), so it never writes into a directory with other files. A run with `--force` keeps the project name, the ports, the Fess version, the folder of `--files` and the AI search mode of that install unless the options and variables below set them again. It never downgrades Fess. To upgrade, read [UPGRADING.md](UPGRADING.md) and run it with `FESS_VERSION` and `--force`. Run `bash install.sh --help` for the options. These environment variables change the defaults:

| Variable | Default | Description |
|----------|---------|-------------|
| `FESS_VERSION` | `15.10.0`, or the installed version with `--force` | Released version (`N.N.N`), 15.10.0 or later; the files come from the tag `vN.N.N`. Earlier versions do not read the initial password from the environment, so the script refuses them |
| `FESS_HTTP_PORT` | `8080` | Host port for Fess |
| `FESS_BIND_ADDRESS` | (all addresses; `127.0.0.1` with `--files`) | IPv4 address of the host that Fess listens on |
| `FESS_PROJECT_NAME` | `fess` | Compose project name; any other name also prefixes the container names, so stacks can coexist |
| `FESS_OPENSEARCH_PORT` | (not published) | Publish OpenSearch on `127.0.0.1:<port>`. By default the installer publishes no OpenSearch port: Fess reaches it over the Compose network, and the OpenSearch of this stack has its security plugin disabled |
| `FESS_WAIT_TIMEOUT` | `300` | Seconds to wait for Fess after the containers start. When set, `--sample` also waits this long for its first result (180 otherwise) |
| `FESS_SAMPLE_URL` | the administrator guide | Start page of `--sample` |
| `FESS_OLLAMA_URL` | `http://host.docker.internal:11434` | Ollama URL as the Fess container reaches it, with `--ai` |
| `FESS_OLLAMA_MODEL` | `gemma4:e4b` | Ollama model, with `--ai` |
| `OPENAI_API_KEY` / `GEMINI_API_KEY` | (asked) | API key, with `--ai openai` / `--ai gemini` |
| `FESS_OPENAI_MODEL` | `gpt-5.4-mini` | OpenAI model, with `--ai openai` |
| `FESS_GEMINI_MODEL` | `gemini-3.5-flash-lite` | Gemini model, with `--ai gemini` |
| `FESS_IMAGE_REGISTRY` | `ghcr.io` | Registry to pull the Fess and OpenSearch images from, as `host[:port][/path]`, such as a mirror of `ghcr.io` that keeps the image names. Stored in `.env`, so `--force` keeps it. The Compose files and the script still come from GitHub. With the Compose files alone, replace `ghcr.io` in their `image:` lines |

```bash
FESS_HTTP_PORT=9080 FESS_PROJECT_NAME=fess-test bash install.sh --dir fess-test
```

`compose.yaml` and `compose-opensearch3.yaml` in the new directory are the unmodified files of the tag. The script keeps its own settings (port, project name, initial password, cipher key, AI search mode) in `compose-install.yaml` and `.env`, so from that directory plain `docker compose ps` and `docker compose down` address the stack (`down -v` also deletes the index).

Without `--sample`, nothing is indexed yet. Add a crawl configuration in the admin console (see [Basic Search Setup](#basic-search-setup)).

### Sample Data (`--sample`)

`bash install.sh --sample` crawls the [Fess administrator guide](https://fess.codelibs.org/stable/admin/index.html) after the start (at most 50 pages, one request per second) and reports when a search returns results. The crawl goes on in the background for about a minute. `FESS_SAMPLE_URL` names another start page; only links below its directory are followed, so crawl only sites you are permitted to crawl. To index the guide in another language, set it to `https://fess.codelibs.org/<lang>/stable/admin/index.html`, where `<lang>` is `ja`, `de`, `es`, `fr`, `ko` or `zh-cn`.

It starts the Default Crawler job, which crawls every enabled crawl configuration, not only this one. To create the crawl configuration, the script writes an admin API access token into the search engine and deletes it before it ends; the token expires after an hour in any case. The crawl configuration, named `Sample: ...`, stays until you delete it.

### Search a Local Folder (`--files`)

```bash
bash install.sh --files ~/Documents/manuals
```

The folder is mounted read-only into the Fess container and crawled; names that start with `.` are skipped. Start the Default Crawler job in System > Scheduler again after the files changed.

Search results let the reader download the files, and everyone may search them. So with `--files`, Fess listens on `127.0.0.1` only. `FESS_BIND_ADDRESS=0.0.0.0` opens it to your network; do that only if everyone there may read those files.

The container reads the files as uid 1001. Colima shares only your home directory by default, and Docker Desktop has its own list under Settings > Resources > File sharing. The script warns when the container cannot see or read the files; it changes no permissions.

### AI Search Mode (`--ai`)

[AI search mode](https://fess.codelibs.org/stable/config/rag-chat.html) answers questions from your search results. It is experimental and off by default. With [Ollama](https://ollama.com/download) running on the same machine:

```bash
ollama pull gemma4:e4b
bash install.sh --sample --ai
```

The chat is then at http://localhost:8080/chat. The script installs the `fess-llm-ollama` plugin and points it at `http://host.docker.internal:11434`. `FESS_OLLAMA_URL` and `FESS_OLLAMA_MODEL` choose another server or model; a run with `--force` keeps them. To turn the mode off again, delete the `FESS_AI_PROVIDER` and `FESS_OLLAMA_` lines in `.env` and run the script with `--force`.

On Linux, Ollama listens on `127.0.0.1` only, which a container cannot reach. Set `OLLAMA_HOST` to the address of the Docker bridge (`docker network inspect bridge`; usually `172.17.0.1`) and restart Ollama. Ollama has no authentication, so do not open it to untrusted networks. The script warns when the Fess container cannot reach it.

With OpenAI or Google Gemini instead of Ollama:

```bash
bash install.sh --sample --ai openai    # key from OPENAI_API_KEY, or asked
bash install.sh --sample --ai gemini    # key from GEMINI_API_KEY, or asked
```

Your questions and the contents of search results are sent to that provider. The key is stored in `.env` (mode 600); anyone who can read that file, or run `docker inspect` on the Fess container, can see it.

### Uninstall

```bash
bash install.sh --uninstall               # or --dir DIR
```

After you type `yes`, it deletes the containers, the volumes with the index, the crawl settings and the users, and the files the script made. Docker images and your own folders stay.

### Prerequisites

**System Requirements:**
- Docker and Docker Compose installed
- At least 4GB RAM available
- For OpenSearch: `vm.max_map_count` >= 262144

**Set vm.max_map_count (Linux/WSL):**
```bash
# Temporary
sudo sysctl -w vm.max_map_count=262144

# Permanent
echo 'vm.max_map_count=262144' | sudo tee -a /etc/sysctl.conf
```

### Standard Deployment

The Compose files live in the `compose/` directory, so clone the repository and move there first. The commands that follow assume that working directory unless they change it themselves.

```bash
# Clone the repository
git clone https://github.com/codelibs/docker-fess.git
cd docker-fess/compose

# Start Fess with OpenSearch
docker compose -f compose.yaml -f compose-opensearch3.yaml up -d
```

Fess is then available at http://localhost:8080.

### With OpenSearch Dashboards

```bash
docker compose -f compose.yaml -f compose-opensearch3.yaml -f compose-dashboards3.yaml up -d
```

Fess is at http://localhost:8080 and OpenSearch Dashboards at http://localhost:5601.

### With Object Storage (shelfgate)

```bash
export SHELFGATE_SECRET_KEY=$(openssl rand -hex 20)
docker compose -f compose.yaml -f compose-opensearch3.yaml -f compose-shelfgate.yaml up -d
```

Fess is at http://localhost:8080, with the files under "System > Storage". See [compose/README.md](compose/README.md) for how to crawl them.

### Development Snapshots

The snapshot stack runs the in-development Fess build. `compose/snapshot/compose.yaml` only defines the Fess service, so it has to be combined with a backend, exactly like `compose.yaml`:

```bash
cd docker-fess/compose/snapshot

# Single OpenSearch node
docker compose -f compose.yaml -f ../compose-opensearch3.yaml up -d

# Five-node OpenSearch cluster
docker compose -f compose.yaml -f compose-cluster.yaml up -d
```

## Usage

### Basic Search Setup

1. **Access Fess Admin**: Navigate to http://localhost:8080/admin
   - Sign in as `admin`. After [Quick Install](#quick-install), use the password that `install.sh` printed. The Compose files on their own start with the password `admin`

2. **Create a Web Crawler**:
   - Go to Crawler > Web
   - Add URL: `https://example.com/*`
   - Start crawling from System > Scheduler

3. **Configure Search**:
   - Set crawl schedules, filters, and permissions
   - Monitor crawl status and logs

### Sample Crawl (optional)

`install.sh --sample` (above) does this without any manual step, with web pages. For a stack you started another way, `sample-crawl.sh` indexes three files that ship inside the Fess image (`/usr/share/fess/README.md`, `NOTICE` and `LICENSE`). It reads no website. It creates one File System crawl configuration (depth 0, at most 10 accesses, one thread) through the Admin API and starts the Default Crawler job, which crawls every enabled crawl configuration, not only this one.

The Admin API needs an access token, so this takes a few manual steps first:

1. Sign in to the admin console at http://localhost:8080/admin (see [Basic Search Setup](#basic-search-setup) for the password). If it is still `admin`, set a new one (Fess 15.10 and later ask for it at the first sign-in).
2. Go to System > Access Token > Create New, enter the permission `{role}admin-api`, create it and copy the token.
3. Run the script. The token is read from the environment and sent to curl on stdin, not in the command line:

```bash
FESS_ACCESS_TOKEN=<token> bash sample-crawl.sh
```

When it reports hits, search for `apache` at http://localhost:8080/ (it matches the three files). `FESS_URL` (default `http://localhost:8080`) and `FESS_WAIT_TIMEOUT` (default 180 seconds) change the target and the wait, and `FESS_SAMPLE_URL` crawls web pages below that URL instead of the three files. Delete the token in the admin console when you are done. The script was checked against the Fess 15.9.0 and 15.10.0 images.

### Image Variants

Each Fess line is built on three bases, and from 15.9 each base also comes as a slim variant:

| Snapshot tag | Base | Thumbnail tools | Plugins installed at build time |
|--------------|------|-----------------|---------------------------------|
| `snapshot` | Alpine 3.24, Eclipse Temurin 21 JRE | none | the seven listed under [Bundled Plugins](#bundled-plugins) |
| `snapshot-noble` | Ubuntu Noble, Azul Zulu 21 JRE | ImageMagick, poppler-utils, unoconv with the LibreOffice Writer, Calc and Impress filters | the seven |
| `snapshot-al2023` | Amazon Linux 2023 minimal, Amazon Corretto 21 headless | ImageMagick, poppler-utils | the seven |
| `snapshot-slim` | Alpine 3.24, Eclipse Temurin 21 JRE | none | none |
| `snapshot-slim-noble` | Ubuntu Noble, Azul Zulu 21 JRE | none | none |
| `snapshot-slim-al2023` | Amazon Linux 2023 minimal, Amazon Corretto 21 headless | none | none |

The Thumbnail tools column is what `bin/generate-thumbnail` uses for images, PDF and Office documents. Fess makes the thumbnail of an HTML page from an image in the page; a screenshot of the page comes from the `fess-thumbnail-playwright` plugin, which no image installs and which needs Node.js (see [Playwright](#playwright)).

Release images put the same suffixes after the version, as in `15.10.0-noble` or `15.10.0-slim-noble`. The slim variants start with the 15.9 line, so there is no slim image of 15.8.0 or earlier.

**Pin the version tag.** Name the full tag in every `image:` line and `docker pull`, as the Compose files here do (`ghcr.io/codelibs/fess:15.10.0`). `latest` is not maintained: `ghcr.io/codelibs/fess:latest`, which is what a pull without a tag fetches, is a single-architecture Fess 13.12.0 image from 2021, and there is no floating `15` or `15.10` tag either. Move to a newer release by changing the tag.

A slim image is the Fess distribution and nothing else, which leaves out:

- **Groovy.** A data store, job or crawler script with `script_type=groovy`, or with no `script_type` at all, which still resolves to groovy, fails with `groovy is not found`. Set `script_type=javascript` on it, or add `fess-script-groovy`.
- **`s3:` and `gcs:`** crawling and storage, and **every `sso.type`**.
- **Thumbnails of images, PDF and Office documents.** `bin/generate-thumbnail` makes them with the tools above, so only HTML pages get thumbnails, and each failure is logged at WARN.

Add a plugin back at startup with `FESS_PLUGINS` (for example `FESS_PLUGINS=fess-sso-saml:15.10.0`), or at build time in a derived image with `bin/fess-setup install plugin`.

The Alpine and Noble images, slim or not, put the Java runtime on the bare distribution image instead of copying it from a Java base image: the Alpine images download the Eclipse Temurin JRE from the Adoptium release named by `TEMURIN_VERSION` in their Dockerfile, and the Noble images download the Azul Zulu JRE named by `ZULU_VERSION` and `JRE_VERSION` from `cdn.azul.com`, checking it against the checksum Azul publishes (Zulu is used because it has glibc aarch64 builds). Both leave out the class data sharing archive the JVM maps only for a heap above 32 GB; such a heap starts without class data sharing. The Amazon Linux 2023 images install the headless Corretto runtime onto the minimal Amazon Linux image, so neither variant carries JDK tools such as `jcmd` or `jstack`. Every image runs with the `en_US.UTF-8` locale.

Every image also keeps only its own architecture's native library in zstd-jni, the jar that extracts `.zst` and `.tar.zst` files. The distribution bundles one for each of 17 OS and architecture combinations, so the jar shrinks from 6.5 MB to about 0.4 MB.

#### Bundled Plugins

15.9 also moved several features out of the war and into plugins. **The images install the seven
below at build time** with `bin/fess-setup install plugin`, so those features work as they did in
the 15.8 images and none of these belongs in `FESS_PLUGINS`. The Playwright crawler is not one of
the seven (see [Playwright](#playwright)). The slim variants are the exception: they install none of them (see
[Image Variants](#image-variants)), and on those this table is the list of what to add back:

| What stops working without it | Plugin |
|-------------------------------|--------|
| `script_type=groovy` -- and any data store, job or crawler script that leaves `script_type` unset, which still resolves to groovy | `fess-script-groovy` |
| `s3:` crawling and the S3 storage backend | `fess-storage-s3` |
| `gcs:` crawling and the GCS storage backend | `fess-storage-gcs` |
| `sso.type=saml` | `fess-sso-saml` |
| `sso.type=spnego` | `fess-sso-spnego` |
| `sso.type=entraid`, and the legacy `aad` | `fess-sso-entraid` |
| `sso.type=oic` -- the one name that differs from its plugin's | `fess-sso-oidc` |

To drop one from an image, run `bin/fess-setup remove plugin <name>` in a derived image. Keep a
plugin on the same line as the Fess it runs in: a 15.9 SSO plugin in a 15.8 Fess registers a
second copy of an authenticator that war already declares, and `/sso/` then fails.

### Environment Variables

Configure Fess behavior through environment variables:

```yaml
environment:
  # Search backend configuration
  - SEARCH_ENGINE_HTTP_URL=http://search01:9200
  
  # Dictionary and data paths
  - FESS_DICTIONARY_PATH=/usr/share/opensearch/config/dictionary/
  
  # Heap size (see Memory Settings below)
  - FESS_HEAP_SIZE=1g

  # Extra JVM options. Do not put -Xms / -Xmx here.
  - FESS_JAVA_OPTS=-Djavax.net.ssl.trustStore=/opt/fess/truststore.jks

  # Plugin installation
  - FESS_PLUGINS=fess-ds-wikipedia:15.10.0 fess-ds-git:15.10.0
```

The full set the images understand:

| Variable | Default | Description |
|----------|---------|-------------|
| `SEARCH_ENGINE_HTTP_URL` | `http://localhost:9200` | Backend search engine URL |
| `SEARCH_ENGINE_TYPE` | (none) | Set to `vanilla` (Fess 15.9 or later; `cloud` on earlier releases) for a plain OpenSearch without the Fess plugins, such as Amazon OpenSearch Service (`aws` adds AWS-specific behavior on top of `vanilla`). It needs the `analysis-kuromoji`, `analysis-nori`, `analysis-smartcn` and k-NN plugins. That mode analyzes Japanese, Korean and Simplified Chinese with these stock analyzers instead of the Fess ones, has no Vietnamese or Traditional Chinese analyzer, and loses minhash near-duplicate detection, the collapsing of similar results and the dictionary admin UI |
| `SEARCH_ENGINE_USERNAME` | (none) | Username, when the search engine requires authentication |
| `SEARCH_ENGINE_PASSWORD` | (none) | Password, when the search engine requires authentication. The images of Fess 15.10 or later (`snapshot` until 15.10.0 is released) hand it to Fess as the environment variable `FESS_CONFIG_SEARCH_ENGINE_PASSWORD`, so `ps` and `docker top` do not show it. The images of 15.9 and earlier pass it as the JVM option `-Dfess.config.search_engine.password`, which they do show |
| `FESS_DICTIONARY_PATH` | `/var/lib/opensearch/config/` | Dictionary directory shared with OpenSearch: the `configsync.config_path` of that OpenSearch. Set it to `/usr/share/opensearch/config/dictionary/` for the `fess-opensearch` image; the default does not match it. See below |
| `FESS_PORT` | `8080` | Port Fess listens on inside the container |
| `FESS_CONTEXT_PATH` | `/` | Context path Fess is served under, e.g. `/fess` |
| `FESS_HEAP_SIZE` | `512m` | Heap size; see Memory Settings below |
| `FESS_MIN_MEM` / `FESS_MAX_MEM` | (none) | Asymmetric heap bounds; see Memory Settings below |
| `FESS_HEAP_NEWSIZE` | (none) | Size of the young generation, passed to the JVM as `-Xmn`, e.g. `256m` |
| `FESS_JAVA_OPTS` | (none) | Extra JVM options, mainly `-Dfess.config.*` and `-Dfess.system.*`. `ps` and `docker top` show them. Fess 15.10 or later warns at start about a password or an API key given here; set the environment variable of the key instead, e.g. `FESS_CONFIG_RAG_LLM_GEMINI_API_KEY` for `rag.llm.gemini.api.key` (`FESS_SYSTEM_` for a `system.properties` key). Fess 15.9 does not read those variables, so on the `15.9.0` images a password or an API key given at start has to go here |
| `FESS_USE_IPV4` | (none) | Any non-empty value makes the JVM prefer the IPv4 stack (`-Djava.net.preferIPv4Stack=true`) |
| `FESS_PROXY_HOST` / `FESS_PROXY_PORT` | (none) | Proxy for the Fess application's HTTP and HTTPS connections (`-Dhttp.proxyHost`, `-Dhttps.proxyHost` and the matching `proxyPort` options). It applies to the whole JVM, so Fess's own requests to the search engine use it too: add the search engine's host to `FESS_NON_PROXY_HOSTS` unless the proxy can reach it. The web crawl runs in a child JVM and does not use it |
| `FESS_NON_PROXY_HOSTS` | (none) | Hosts that bypass the proxy for HTTP and HTTPS, separated by `\|` (`-Dhttp.nonProxyHosts`), e.g. `search01\|localhost` |
| `FESS_PLUGINS` | (none) | Space-separated `plugin-name:version` list to install at startup. From 15.11, installing one removes the other versions of that plugin from the plugin directory |
| `FESS_SESSION_STORE` | (none) | Set to `opensearch` to keep the HTTP sessions in the search engine, so that several Fess containers behind a load balancer share them (experimental, Fess 15.10 or later). When unset, each container keeps its sessions in memory. Set it on every one of those containers. See [Sharing HTTP Sessions Between Nodes](https://fess.codelibs.org/15.11/config/session-store.html) |
| `PLAYWRIGHT_NODEJS_PATH` | (none) | Node.js executable for the Playwright plugins (`fess-crawler-playwright` for crawling and `fess-thumbnail-playwright` for thumbnails, Fess 15.9 or later). When unset, Fess uses the one `bin/fess-setup install nodejs` installed under `/usr/share/fess/nodejs/`, if any. The images ship neither the plugin nor Node.js |
| `FESS_CONF_PATH` | `/etc/fess` | Configuration directory; see below |
| `FESS_OVERRIDE_CONF_PATH` | `/opt/fess` | Extra configuration directory placed ahead of `FESS_CONF_PATH` on the classpath, so a file mounted here replaces the packaged one; see below |
| `FESS_LOG_PATH` | `/var/log/fess` | Directory for the application log and the GC log; see below |
| `FESS_TEMP_PATH` | `/var/tmp/fess` | Temporary directory of the Fess JVM (`java.io.tmpdir`); see below |
| `FESS_VAR_PATH` | `/var/lib/fess` | Directory for the files Fess writes at run time, such as thumbnails and the embedded Tomcat's base directory; see below |
| `FESS_LOG_LEVEL` | `warn` | Log level of the Fess application, e.g. `info` or `debug` |
| `APP_NAME` | `fess` | Base name of the application log (`<APP_NAME>.log`) and the GC log (`gc-<APP_NAME>.log`). The entrypoint only follows `fess.log`, so under another name `docker logs` no longer shows the application log |
| `FESS_USE_GC_LOGGING` | (none) | Any non-empty value turns on JVM GC logging to `gc-<APP_NAME>.log` in `FESS_LOG_PATH` (up to 5 files of 64 MB) |
| `PING_INTERVAL` | `60` | Seconds between the entrypoint's health probes |
| `PING_RETRIES` | `5` | Consecutive failed probes, once Fess has answered at least once, before the entrypoint gives up and the container exits |
| `PING_STARTUP_RETRIES` | `10` | Failed probes allowed before Fess has answered for the first time |
| `RUN_SHELL` | (none) | Set to `true` to start Fess and then run `/bin/bash` instead of the health-probe loop, so the `PING_*` settings no longer apply. The container lives as long as that shell: start it with `-it`, because without a terminal the shell exits at once and the container with it |

`FESS_DICTIONARY_PATH` has to be the same path as the `configsync.config_path` of the OpenSearch Fess talks to, because Fess puts it into the analyzer definitions of the indices it creates, and OpenSearch 3.8 and later only accept dictionary files inside their own config directory. The `fess-opensearch` image reads `configsync.config_path` from its own `FESS_DICTIONARY_PATH`, so give both containers `/usr/share/opensearch/config/dictionary/`, as the Compose files do. The default shown above is what the Fess image falls back to when the variable is unset. It is outside that config directory, so index creation fails with `Resource path must be inside config directory` and Fess does not start. A plain OpenSearch (`SEARCH_ENGINE_TYPE=vanilla`) has no dictionaries, and its index definitions do not use the path.

`FESS_CONF_PATH`, `FESS_OVERRIDE_CONF_PATH`, `FESS_LOG_PATH`, `FESS_TEMP_PATH` and `FESS_VAR_PATH` can be changed on the Alpine images (`15.10.0`, `15.10.0-slim`, `15.9.0`, `15.9.0-slim`, `snapshot`, `snapshot-slim`) only. The Noble and AL2023 images, slim or not, assign them from `/etc/default/fess` (`/etc/sysconfig/fess` on AL2023) when Fess starts, so a value passed with `-e` is ignored there.

Fess writes to `/var/lib/fess` and `/var/log/fess` as the `fess` user (uid 1001), so a volume or host directory mounted on one of them has to be writable by that user, for example after `chown 1001:1001` on the host directory. A named volume that starts empty takes the owner from the image. The Noble images, slim or not, change the owner of these two directories at start. The other images leave the owner as it is; of those, `snapshot`, `snapshot-slim`, `snapshot-al2023` and `snapshot-slim-al2023` log a warning that names the directory.

The health check builds its URL from `FESS_PORT` and `FESS_CONTEXT_PATH`, so moving Fess to another port or context path does not make the container report unhealthy.

Startup is counted separately from an outage. Fess has not answered yet while it is still starting, and on a loaded host that takes longer than a running instance ever goes unanswered; counting those probes against `PING_RETRIES` used to kill a container that was only slow to come up. With the defaults, Fess has ten minutes to answer for the first time, and five consecutive failed probes after that end the container.

`FESS_JAVA_OPTS` is split on whitespace, so an option whose value contains a space breaks the JVM command line: the container fails with `Could not find or load main class` and then exits. Options with such a value belong in `/opt/fess/fess_config.properties` (see `FESS_OVERRIDE_CONF_PATH`) instead.

#### Memory Settings

The heap comes from `FESS_HEAP_SIZE`, or from the `FESS_MIN_MEM` / `FESS_MAX_MEM` pair when you want an asymmetric heap:

| Variables | Resulting JVM flags |
|-----------|---------------------|
| `FESS_HEAP_SIZE=1g` | `-Xms1g -Xmx1g` |
| `FESS_MIN_MEM=512m` and `FESS_MAX_MEM=2g` | `-Xms512m -Xmx2g` |
| both of the above | `-Xms1g -Xmx1g`; `FESS_HEAP_SIZE` wins |
| none of them | `-Xms512m -Xmx512m`, the container default |

Set both halves of the pair. An unset half falls back to the Fess default (`256m` for the minimum, `2g` for the maximum), not to the container default.

Do not pass `-Xms` or `-Xmx` through `FESS_JAVA_OPTS`. Fess appends the pair it derives from the variables above *after* everything in `FESS_JAVA_OPTS`, and the JVM keeps the last value it is given, so heap flags placed there are discarded without a warning.

### Multi-Instance Deployment

Run multiple Fess instances sharing one OpenSearch cluster:

```bash
cd docker-fess/compose/multi-instance

# Start OpenSearch + 2 Fess instances
docker compose -f compose.yaml -f compose-fess01.yaml -f compose-fess02.yaml up -d
```

Instance 1 is at http://localhost:8080 and instance 2 at http://localhost:8081. Each instance uses separate indices for data isolation.

### Service URLs

| Service | URL | Purpose |
|---------|-----|---------|
| Fess Web UI | http://localhost:8080 | Main search interface |
| Fess Admin | http://localhost:8080/admin | Administration panel |
| OpenSearch API | http://localhost:9200 | Direct search engine access |
| OpenSearch Dashboards | http://localhost:5601 | Data visualization |
| shelfgate | http://localhost:9000 | S3 API of the object storage |

## Development

### Building Images

**Fess Application:**
```bash
# Build specific version
docker build --rm -t ghcr.io/codelibs/fess:15.10.0 ./fess/15.10/

# Build another release: give the SHA-256 of its package as well
docker build --build-arg FESS_VERSION=<version> --build-arg FESS_SHA256=<sha256> -t my-fess ./fess/15.10/

# Build the slim variant of the snapshot image
docker build --rm -t ghcr.io/codelibs/fess:snapshot-slim ./fess/snapshot-slim/
```

The build of a release compares the downloaded Fess package with `FESS_SHA256`, and fails when the
value is missing or differs. Each Dockerfile holds the value of its own package: zip for the Alpine
images, deb for the Noble ones and rpm for the Amazon Linux ones. It is the SHA-256 shown beside
the asset of the [Fess release](https://github.com/codelibs/fess/releases). A snapshot is rebuilt
all the time and is not compared.

**OpenSearch with Fess Plugins:**
```bash
# Build OpenSearch image
docker build --rm -t ghcr.io/codelibs/fess-opensearch:3.10.1 ./opensearch/3.10/
```

Besides the Fess plugins (`analysis-fess`, `analysis-extension`, `minhash`, `configsync`), the image installs `analysis-nori` and `analysis-smartcn`. `analysis-fess` builds its Korean and Chinese tokenizers on them and returns no tokens for those languages without them. `opensearch/3.10` (from `fess-opensearch:3.10.1`) and `opensearch/snapshot` install them; the older directories do not.

### Project Structure

```
docker-fess/
├── fess/                    # Fess Docker images
│   ├── 15.10/              # Latest stable version
│   ├── 15.9/               # Previous versions
│   ├── snapshot/           # Development builds
│   └── snapshot-slim/      # Development builds, slim variant
├── opensearch/             # OpenSearch images with Fess plugins
│   ├── 3.10/              # Latest OpenSearch
│   ├── 3.9/               # Previous versions
│   └── 3.8/
├── elasticsearch/          # Elasticsearch images (legacy)
├── install.sh              # Quick installer (see Quick Install)
└── compose/                # Docker Compose configurations
    ├── compose.yaml        # Base Fess service
    ├── compose-opensearch3.yaml  # OpenSearch 3.x
    ├── compose-dashboards3.yaml  # OpenSearch Dashboards
    ├── compose-shelfgate.yaml  # shelfgate object storage
    ├── multi-instance/     # Multi-instance setup
    ├── snapshot/           # Development snapshot builds
    └── vanilla/            # Stock OpenSearch, without the Fess plugins
```

### Configuration Files

**Key Configuration Locations:**
- `/etc/fess/` - Main configuration directory
- `/opt/fess/` - Custom configuration overrides  
- `/var/log/fess/` - Application logs
- `/var/lib/fess/` - Variable data storage

**Custom Index Configuration:**
```bash
# Configure separate indices for multi-instance
FESS_JAVA_OPTS="-Dfess.config.index.document.search.index=myapp.search \
                -Dfess.config.index.document.update.index=myapp.update \
                -Dfess.config.index.config.index=myapp_config"
```

### Version Matrix

| Fess Version | OpenSearch | Elasticsearch | Java | Base Image |
|--------------|------------|---------------|------|------------|
| 15.10.0 | 3.10.1 | - | 21 | Alpine/Ubuntu Noble/Amazon Linux 2023, each also slim |
| 15.9.0 | 3.9.0 | - | 21 | Alpine/Ubuntu Noble/Amazon Linux 2023, each also slim |
| 15.8.0 | 3.8.0 | - | 21 | Alpine/Ubuntu Noble/Amazon Linux 2023 |
| 15.7.0 | 3.7.0 | - | 21 | Alpine/Ubuntu Noble/Amazon Linux 2023 |
| 15.6.0 | 3.6.0 | - | 21 | Alpine/Ubuntu Noble/Amazon Linux 2023 |
| 15.5.1 | 3.5.0 | - | 21 | Alpine/Ubuntu Noble/Amazon Linux 2023 |
| 15.4.0 | 3.4.0 | - | 21 | Alpine/Ubuntu Noble/Amazon Linux 2023 |
| 15.3.0 | 3.3.0 | - | 21 | Alpine/Ubuntu Noble/Amazon Linux 2023 |
| 15.2.0 | 3.2.0 | - | 21 | Alpine/Ubuntu Noble/Amazon Linux 2023 |
| 15.1.0 | 3.1.0 | - | 21 | Alpine/Ubuntu Noble/Amazon Linux 2023 |
| 15.0.0 | 2.15 | 8.10+ | 17 | Alpine |
| 14.x | 2.x | 7.17/8.x | 11 | Alpine |

### Releasing the Installer

The documented install command downloads `install.sh` from the release marked **latest**, so a change on `main` reaches users only with a release.

1. Create a release for a tag on `main` (`vX.Y.Z`, or `vX.Y.Z-N` for a fix of the installer only) as a **pre-release**.
2. Wait for the "Release installer" workflow to attach `install.sh` and `sample-crawl.sh`, and try the script from `releases/download/<tag>/install.sh`.
3. Mark the release as latest. To roll back, mark the previous one as latest.

Never mark a release without these two files as latest: the documented command would fail with 404. A release of a tag made before this workflow existed (such as `v15.10.0`) gets no files.

## Troubleshooting

### Common Issues

**Container fails to start:**
```bash
# Check vm.max_map_count
cat /proc/sys/vm/max_map_count  # Should be >= 262144

# Check container logs
docker compose logs fess01
docker compose logs search01
```

**`docker logs` does not show every log file:**

The entrypoint follows six files in `/var/log/fess`: `fess.log`, `fess-crawler.log`, `fess-suggest.log`, `fess-thumbnail.log`, `fess-llm.log` and `audit.log`. `fess-urls.log` and `searchlog.log` are written to the same directory but are not followed, so they never reach `docker logs`. Read them from inside the container:

```bash
docker exec fess01 tail -f /var/log/fess/fess-urls.log
docker exec fess01 tail -f /var/log/fess/searchlog.log
```

`fess01` is the container name used by `compose/compose.yaml`; use your own container name otherwise. The directory is the `FESS_LOG_PATH` value (default `/var/log/fess`).

**Out of memory errors:**

Raise the heap in the `environment:` block of the Fess service. Exporting the variable in your shell has no effect, because `compose.yaml` does not pass the host environment through:

```yaml
services:
  fess01:
    environment:
      - "FESS_HEAP_SIZE=2g"
```

Recreate the container afterwards so the new value is applied.

**Search not working:**
```bash
# Verify OpenSearch connection
curl http://localhost:9200/_cluster/health

# Check Fess connectivity
docker compose exec fess01 curl http://search01:9200
```

**Data persistence:**
```bash
# List volumes
docker volume ls | grep compose

# Remove volumes (WARNING: deletes data)
docker volume rm compose_search01_data compose_search01_dictionary
```

### Performance Tuning

**For production deployments:**

1. **Memory allocation:**
   - Fess: 2-4GB heap (`FESS_HEAP_SIZE=2g`)
   - OpenSearch: 50% of available RAM (`OPENSEARCH_JAVA_OPTS=-Xms2g -Xmx2g`)

2. **Storage optimization:**
   - Use SSD storage for OpenSearch data volumes
   - Separate OS disk from data volumes

3. **Network configuration:**
   - Use dedicated network for container communication
   - Configure proper DNS resolution

## Advanced Usage

### Custom Plugins

Install additional Fess plugins:

```yaml
environment:
  - FESS_PLUGINS=fess-ds-wikipedia:15.10.0 fess-ds-git:15.10.0
```

Entries are `plugin-name:version` pairs separated by spaces, and the name has to start with one of `fess-crawler-`, `fess-ds-`, `fess-ingest-`, `fess-llm-`, `fess-script-`, `fess-sso-`, `fess-storage-`, `fess-thumbnail-` or `fess-webapp-`. JSP theme plugins (`fess-theme-`) are not accepted since Fess 15.9, which serves the search UI from themes. A name that is not recognized, or a version that cannot be downloaded, is skipped and does not stop the container from starting, so check the boot log after adding a plugin.

Semantic search no longer needs a plugin. It became part of Fess in 15.8, and `fess-webapp-semantic-search` is not published for 15.8 or later.

### Playwright

From Fess 15.9 the Playwright crawler (`fess-crawler-playwright`) and the Playwright thumbnail generator (`fess-thumbnail-playwright`) are plugins, and both run Playwright's driver on Node.js, which the Fess distribution no longer carries. No image installs either plugin or Node.js. To use one of them, add:

- the plugin, with `FESS_PLUGINS`, for example `FESS_PLUGINS=fess-crawler-playwright:15.10.0`;
- Node.js, either with `bin/fess-setup install nodejs` in a derived image (`bin/fess.in.sh` finds what it installs under `/usr/share/fess/nodejs/`), or as any Node.js executable that `PLAYWRIGHT_NODEJS_PATH` points at;
- the system libraries Chromium needs, which `compose/playwright/Dockerfile` installs for the Noble image. That Dockerfile also installs the first two items, so building `compose/playwright` is enough.

Until the plugin and Node.js are both added, a crawl configuration with `client.crawlerClients=playwright:...` is still crawled, but with the plain HTTP client, so text
that only JavaScript produces is not indexed, and the crawl job still ends successfully. Each
crawl logs one warning in `fess-crawler.log` for every such crawl configuration.

### Running Behind a Reverse Proxy

When TLS is terminated at a proxy in front of Fess, the container still speaks plain HTTP, and two settings have to be told about the public origin.

```yaml
services:
  fess01:
    environment:
      - "FESS_JAVA_OPTS=-Dfess.config.session.cookie.secure=true -Dfess.config.theme.api.csrf.server.origins=https://fess.example.com"
```

`session.cookie.secure` ships blank, which leaves the `Secure` attribute to Tomcat, and Tomcat only adds it when the request it sees is HTTPS. Behind a TLS-terminating proxy that request is HTTP, so `JSESSIONID` goes out without `Secure` unless this is set to `true`. Keep it blank for plain-HTTP development, because the browser will not send the cookie back over HTTP once it is set.

`theme.api.csrf.server.origins` is the list of origins the v2 API treats as its own. It also ships blank, and the API then reconstructs the expected origin from the request, which does not match the proxy's public origin. `POST /api/v2/login` through a proxy is rejected with `cross-site request blocked` until the public origin is listed here.

Fess has no key store option of its own, so terminate TLS at the proxy rather than in the container.

### Backup and Recovery

```bash
# Backup OpenSearch data
docker run --rm -v compose_search01_data:/data -v $(pwd):/backup alpine tar czf /backup/opensearch-backup.tar.gz /data

# Restore OpenSearch data
docker run --rm -v compose_search01_data:/data -v $(pwd):/backup alpine tar xzf /backup/opensearch-backup.tar.gz -C /
```

## License

[Apache License 2.0](LICENSE)

Copyright 2016-2026 CodeLibs Project and the Others.
