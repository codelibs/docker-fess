Docker Compose for Fess
=======================

## Description

This repository provides compose files for running Fess and OpenSearch with Docker Compose.

Compose command is available on Docker Desktop.
Therefore, Windows and Mac users do not need to install it.
For Linux users, please see [Installing Compose V2](https://docs.docker.com/compose/cli-command/#installing-compose-v2).

## Compose Files

| File | Description |
|------|-------------|
| `compose.yaml` | Base configuration for Fess (required) |
| `compose-opensearch3.yaml` | OpenSearch 3.x backend |
| `compose-dashboards3.yaml` | OpenSearch Dashboards for visualization |
| `compose-shelfgate.yaml` | [shelfgate](https://github.com/codelibs/shelfgate), S3-compatible storage for the storage page |
| `compose-ollama.yaml` | Ollama LLM service with NVIDIA GPU support |
| `compose-gemini.yaml` | Google Gemini LLM (cloud API) for AI/RAG Chat |
| `compose-openai.yaml` | OpenAI LLM (cloud API) for AI/RAG Chat |
| `compose-mcp.yaml` | MCP server for claude.ai and ChatGPT, with sign-in to Fess |

Three further stacks live in their own directories and are run from there:

| Directory | Description |
|-----------|-------------|
| `snapshot/` | The in-development Fess build (`compose.yaml` plus a backend, or `compose-cluster.yaml` for five OpenSearch nodes) |
| `multi-instance/` | Several Fess instances over one OpenSearch cluster |
| `vanilla/` | Stock OpenSearch without the Fess plugins (`compose.yaml` plus `compose-opensearch3.yaml`) |

## Usage

### Fess with OpenSearch

```bash
docker compose -f compose.yaml -f compose-opensearch3.yaml up -d
```

### Fess with OpenSearch and Dashboards

```bash
docker compose -f compose.yaml -f compose-opensearch3.yaml -f compose-dashboards3.yaml up -d
```

### Fess with OpenSearch and shelfgate (Object Storage)

```bash
export SHELFGATE_SECRET_KEY=$(openssl rand -hex 20)
docker compose -f compose.yaml -f compose-opensearch3.yaml -f compose-shelfgate.yaml up -d
```

Every `docker compose` command with this file needs `SHELFGATE_SECRET_KEY`, so keep the value
and export it again in a new shell. To change it, export a new one and run `up -d` again.

Manage the files under "System > Storage". Fess creates the bucket `fess` when that page is
opened for the first time. To make the files searchable, create a file crawling configuration
with the path `s3://fess/` and these configuration parameters:

```
client.endpoint=http://shelfgate01:9000
client.accessKey=fess
client.secretKey=<value of SHELFGATE_SECRET_KEY>
client.region=us-east-1
```

Update them as well when you change the key. This is the administrator key of shelfgate; to crawl
with a read-only one, add a user as described in the shelfgate README. The slim images of Fess
also need `FESS_PLUGINS=fess-storage-s3:15.10.0`.

shelfgate keeps every object as a plain file, by default in the Docker volume
`compose_shelfgate-data`. See the comments in `compose-shelfgate.yaml` to use a local directory.

### Fess with OpenSearch and Ollama with GPU (AI/RAG Chat)

GPU support requires [NVIDIA Container Toolkit](https://docs.nvidia.com/datacenter/cloud-native/container-toolkit/install-guide.html).

```bash
docker compose -f compose.yaml -f compose-opensearch3.yaml -f compose-ollama.yaml up -d
```

After starting, pull an LLM model:

```bash
docker exec -it ollama01 ollama pull gemma4:e4b
```

### Fess with OpenSearch and Google Gemini (AI/RAG Chat)

```bash
export GEMINI_API_KEY="AIzaSy..."  # Get one at https://aistudio.google.com/apikey
docker compose -f compose.yaml -f compose-opensearch3.yaml -f compose-gemini.yaml up -d
```

The Gemini overlay installs the `fess-llm-gemini` plugin via `FESS_PLUGINS`,
sets `rag.chat.enabled=true` and `rag.llm.name=gemini`, and passes the API key
as the environment variable `FESS_CONFIG_RAG_LLM_GEMINI_API_KEY` (Fess 15.10 or later).
Override the model with `GEMINI_MODEL` (default: `gemini-3.5-flash-lite`).

### Fess with OpenSearch and OpenAI (AI/RAG Chat)

```bash
export OPENAI_API_KEY="sk-..."  # Get one at https://platform.openai.com/api-keys
docker compose -f compose.yaml -f compose-opensearch3.yaml -f compose-openai.yaml up -d
```

The OpenAI overlay installs the `fess-llm-openai` plugin via `FESS_PLUGINS`,
sets `rag.chat.enabled=true` and `rag.llm.name=openai`, and passes the API key
as the environment variable `FESS_CONFIG_RAG_LLM_OPENAI_API_KEY` (Fess 15.10 or later).
Override the model with `OPENAI_MODEL` (default: `gpt-5.4-mini`).

### Fess with OpenSearch as an MCP Server (claude.ai, ChatGPT)

```bash
export MCP_PUBLIC_URL="https://fess.example.com"  # the public https URL of this Fess, on port 443
docker compose -f compose.yaml -f compose-opensearch3.yaml -f compose-mcp.yaml up -d
```

The MCP overlay installs the `fess-webapp-mcp` plugin via `FESS_PLUGINS` and lets users of claude.ai and ChatGPT
(Experimental) search Fess with their own permissions, after they sign in to Fess. Add `$MCP_PUBLIC_URL/mcp` to the
service as a custom connector. **Search results and document text are sent to that service**; set `MCP_REDIRECT_URIS`
to allow only one of them.

It does not provide HTTPS: put a reverse proxy with a certificate in front of port 8080.

- Set a new `admin` password before others can reach Fess: the Compose files start with the password `admin`, and
  anyone who signs in with it can set a new one. To do it first, close port 8080 to the network, start the stack
  without `compose-mcp.yaml`, sign in at http://localhost:8080/admin, set the new password when Fess asks for it,
  and then run the command above.
- Set `MCP_TRUSTED_PROXIES` to the IP address Fess sees for the proxy, or all users share the sign-in limits. Until it
  is set, the Fess log names the address in a warning about `rate.limit.trusted.proxies` once the proxy sends
  `X-Forwarded-For`.
- Keep port 8080 itself closed to the network, and sign in through the https URL: the session cookie is sent over
  https only.
- Only a few paths have to be reachable from the internet; see
  [Web-hosted clients](https://github.com/codelibs/fess-webapp-mcp#web-hosted-clients).

### Fess Snapshot Builds

`snapshot/compose.yaml` defines only the Fess service, exactly like `compose.yaml`, so it has to be combined with a backend. Run it from `snapshot/`:

```bash
cd snapshot
docker compose -f compose.yaml -f ../compose-opensearch3.yaml up -d
```

Use `compose-cluster.yaml` instead of `../compose-opensearch3.yaml` for a five-node OpenSearch cluster.

### Tips: Using a Local Directory for Ollama Model Data

By default, Ollama model data is stored in a Docker volume. If you prefer to use a local directory (e.g., for sharing models across environments or easier backups), see the comments in `compose-ollama.yaml` for instructions on switching the volume configuration.

### Stop Fess

```bash
docker compose -f compose.yaml -f compose-opensearch3.yaml down
```

### Remove Local Volumes

```bash
docker volume rm compose_search01_data compose_search01_dictionary
```

## Service URLs

| Service | URL | Description |
|---------|-----|-------------|
| Fess | http://localhost:8080 | Enterprise search web UI |
| OpenSearch | http://localhost:9200 | Search engine API |
| OpenSearch Dashboards | http://localhost:5601 | Data visualization (when enabled) |
| shelfgate | http://localhost:9000 | S3 API (when enabled) |
| Ollama API | http://localhost:11434 | LLM API (when enabled) |
| Google Gemini | https://generativelanguage.googleapis.com | Cloud LLM API (when `compose-gemini.yaml` is used) |
| OpenAI | https://api.openai.com | Cloud LLM API (when `compose-openai.yaml` is used) |

## Environment Variables

### Fess (compose.yaml)

| Variable | Default | Description |
|----------|---------|-------------|
| `SEARCH_ENGINE_HTTP_URL` | `http://search01:9200` | Backend search engine URL |
| `SEARCH_ENGINE_TYPE` | (none) | Set to `vanilla` (Fess 15.9 or later; `cloud` on earlier releases) for a plain OpenSearch without the Fess plugins, as `vanilla/` does. It needs the `analysis-kuromoji`, `analysis-nori`, `analysis-smartcn` and k-NN plugins. That mode analyzes Japanese, Korean and Simplified Chinese with these stock analyzers instead of the Fess ones, has no Vietnamese or Traditional Chinese analyzer, and loses minhash near-duplicate detection, the collapsing of similar results and the dictionary admin UI |
| `SEARCH_ENGINE_USERNAME` | (none) | Username, when the search engine requires authentication |
| `SEARCH_ENGINE_PASSWORD` | (none) | Password, when the search engine requires authentication |
| `FESS_DICTIONARY_PATH` | `/usr/share/opensearch/config/dictionary/` | Path to dictionary files |
| `FESS_PLUGINS` | (none) | Space-separated list of plugins (format: `plugin-name:version`) |

### OpenSearch (compose-opensearch3.yaml)

| Variable | Default | Description |
|----------|---------|-------------|
| `OPENSEARCH_JAVA_OPTS` | `-Xms1g -Xmx1g` | JVM heap size settings |

## Prerequisites

### System Requirements

- Docker and Docker Compose installed
- For OpenSearch: `vm.max_map_count` must be at least 262144

### Setting vm.max_map_count

```bash
# Linux (temporary)
sudo sysctl -w vm.max_map_count=262144

# Linux (permanent)
echo 'vm.max_map_count=262144' | sudo tee -a /etc/sysctl.conf
```

## Notes

### Combining Multiple Services

When using multiple overlay files that set `FESS_JAVA_OPTS`, the last file's value takes precedence. If you need to combine options from multiple services (e.g., Ollama + OCR), create a custom compose file with merged `FESS_JAVA_OPTS`.
The same holds for `FESS_PLUGINS`: list every plugin in one value, separated by spaces.

Example for Ollama + OCR:

```yaml
services:
  fess01:
    environment:
      - "FESS_JAVA_OPTS=-Dfess.config.rag.chat.enabled=true -Dfess.config.rag.llm.ollama.api.url=http://ollama01:11434 -Dfess.config.crawler.document.ocr.enabled=true -Dfess.config.crawler.document.ocr.language=jpn+eng"
```

### Behind an HTTP Proxy (Cloud LLMs)

When the Fess container reaches the Internet through a corporate proxy
(typical for `compose-gemini.yaml` / `compose-openai.yaml`), append the
proxy options to `FESS_JAVA_OPTS` in your overlay file. The API key stays in
`FESS_CONFIG_RAG_LLM_GEMINI_API_KEY` from `compose-gemini.yaml`, so it does not
need to be repeated here:

```yaml
services:
  fess01:
    environment:
      - "FESS_JAVA_OPTS=-Dfess.config.rag.chat.enabled=true -Dfess.system.rag.llm.name=gemini -Dhttps.proxyHost=proxy.example.com -Dhttps.proxyPort=8080"
```

### Why `FESS_JAVA_OPTS` Instead of Bare Environment Variables?

Fess does not auto-map shell-style environment variables such as
`RAG_CHAT_ENABLED` or `RAG_LLM_GEMINI_API_KEY` to internal properties.
RAG / LLM settings are passed as JVM options. From Fess 15.10, a setting can
also be given as the environment variable made from its key: the prefix
`FESS_CONFIG_` or `FESS_SYSTEM_`, then the key in upper case with every
character other than a letter or a digit replaced by `_`. Give a secret such
as an API key that way: a JVM option is shown by `ps` and `docker top`, and
Fess warns at start when one carries a secret.

| Setting kind | JVM option | Environment variable (Fess 15.10 or later) |
|---|---|---|
| `fess_config.properties` keys (`rag.chat.enabled`, `rag.llm.gemini.api.key`, ...) | `-Dfess.config.rag.chat.enabled=true` | `FESS_CONFIG_RAG_LLM_GEMINI_API_KEY=...` |
| `system.properties` keys (`rag.llm.name`) | `-Dfess.system.rag.llm.name=gemini` | `FESS_SYSTEM_RAG_LLM_NAME=gemini` |

`rag.llm.name` is also editable from the admin UI ("System > General"),
which persists the value in OpenSearch. The `-Dfess.system.*` form only
acts as the initial default before that value is written.
