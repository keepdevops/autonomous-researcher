# Install autonomous-researcher

This repository publishes install material and release packages. Application source is not included in the git tree.

## Quick install (Linux)

When a release asset is available:

```bash
curl -fsSL https://raw.githubusercontent.com/keepdevops/autonomous-researcher/main/install.sh | bash
```

The script downloads the latest matching asset from [keepdevops/autonomous-researcher Releases](https://github.com/keepdevops/autonomous-researcher/releases), unpacks it under `~/.autonomous-researcher`, creates a Python virtualenv, installs `requirements.txt`, and places launcher scripts in `~/.local/bin` (or `AUTONOMOUS_RESEARCHER_BIN_DIR`).

Make sure `~/.local/bin` is on your `PATH`.

## Manual download

1. Open [Releases](https://github.com/keepdevops/autonomous-researcher/releases).
2. Download `autonomous-researcher-<version>.tar.gz`.
3. Extract, create a venv with Python 3.11+, and install requirements:

```bash
tar -xzf autonomous-researcher-<version>.tar.gz
cd autonomous-researcher-<version>
python3 -m venv .venv
. .venv/bin/activate
python -m pip install -U pip
python -m pip install -r requirements.txt
```

Asset naming used by `install.sh`:

| Platform | Asset pattern |
|----------|---------------|
| Linux (Python package) | `autonomous-researcher-<version>.tar.gz` |
| Linux x86_64 (alternate name) | `autonomous-researcher-*-linux-x86_64.tar.gz` |

Only platforms that have a published asset are supported for scripted install.

## System requirements

Requirements match the upstream build and run setup documented in the source README and product page.

### Runtime

- Python 3.11+ (Plan A uses `tomllib`)
- On Debian/Ubuntu, install `python3-venv` (for example `python3.12-venv`) so `install.sh` can create a virtualenv
- Docker, for SearXNG (`ar-start-searxng` / `start-searxng.sh`)
- A built llama.cpp `llama-server` binary, set via `config/roles.local.toml` (`llama_binary`) or `LLAMA_BINARY`
- Plan A GGUFs from package `config/models.json` (download with `ar-download-models`)

### Ports (defaults)

| Service | Port |
|---------|------|
| SearXNG | `8888` |
| YaCy (optional) | `8090` |
| Embedder | `8082` |
| Synthesizer | `8084` |
| Verifier | `8085` |
| Planner | `8086` |
| Web UI | `8800` |
| Legacy single LLM | `8081` |

## After install

```bash
# Point llama_binary at your llama-server (config/roles.local.toml or LLAMA_BINARY)
ar-download-models
ar-start-all "What changed in Python 3.13?"
ar-stop

# Or start pieces manually
DETACH=1 ar-start-searxng
ar-start-bots
ar-run "Summarize the latest on <topic>"
ar-serve   # http://127.0.0.1:8800
```

Legacy single-model mode: `RESEARCH_MODE=legacy` with `ar-start-llm` on `:8081`.

Docker Compose in the package can bring up SearXNG (and optional YaCy) with the researcher web UI; Plan A bot servers still run on the host.

## Product site

[https://keepdevops.github.io/autonomous-researcher/](https://keepdevops.github.io/autonomous-researcher/)
