Docker Compose for Fess with Vanilla OpenSearch
===============================================

## Overview

This repository provides compose files for running Fess and OpenSearch with Docker Compose.

**Note:** in this “vanilla” configuration, we do *not* install any of the OpenSearch plugins that Fess normally relies on.
The image in `opensearch/` only adds analysis plugins that OpenSearch publishes. As a result, under this setup:

* Fess’s built-in dictionary management features are *not* available.
* Near-duplicate detection (minhash) and the collapsing of similar results are *not* available.
* Japanese, Korean and Simplified Chinese are analyzed with the stock Kuromoji, Nori and SmartCN analyzers, and there is no Vietnamese or Traditional Chinese analyzer.

## Usage

### Fess with OpenSearch:

```
$ docker compose -f compose.yaml -f compose-opensearch3.yaml up -d
```

### Stop Fess

```
$ docker compose -f compose.yaml -f compose-opensearch3.yaml down
```

### Remove Local Volumes

```
$ docker volume rm vanilla_search01_data 
```


