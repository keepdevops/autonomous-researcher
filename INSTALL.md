# Install autonomous-researcher

This repository publishes install material and release packages. Application source is not included in the git tree.

## One-command install

```bash
curl -fsSL https://keepdevops.github.io/autonomous-researcher/install.sh | bash
```

Supported platforms: **Linux x86_64**, **Linux arm64**, **macOS arm64**.

What the installer does:

1. Detects OS/arch.
2. Installs missing prereqs (asks once before sudo; `--yes` skips the prompt):
   - Python 3.11+ and venv (`apt`/`dnf`, or Homebrew on macOS)
   - Docker Engine + Compose (get.docker.com on Linux; on macOS, Colima + Docker via Homebrew, or an existing Docker Desktop)
   - llama.cpp `llama-server` (prebuilt from [ggml-org/llama.cpp](https://github.com/ggml-org/llama.cpp/releases) for the OS/arch, or a source build if no asset exists)
3. Downloads the latest release package into `~/.autonomous-researcher`, creates a venv, and installs Python deps.
4. Writes `config/roles.local.toml` (`llama_binary`) and `~/.autonomous-researcher/env.sh`.
5. Downloads default Plan A GGUFs into `MODEL_DIR` (about **22 GB** total) unless you pass `--no-models`.
6. Starts SearXNG, runs a health check, and installs `ar-*` launchers in `~/.local/bin`.

### Flags

| Flag | Meaning |
|------|---------|
| `--yes` / `-y` | Do not prompt before sudo / model download confirmation |
| `--no-models` | Skip GGUF download (warns about size; run `ar-download-models` later) |
| `--version [X.Y.Z]` | Print installer version, or install a specific release tag |
| `--uninstall` | Stop SearXNG, remove `~/.autonomous-researcher` and launchers |

Examples:

```bash
curl -fsSL https://keepdevops.github.io/autonomous-researcher/install.sh | bash -s -- --yes
curl -fsSL https://keepdevops.github.io/autonomous-researcher/install.sh | bash -s -- --yes --no-models
curl -fsSL https://keepdevops.github.io/autonomous-researcher/install.sh | bash -s -- --uninstall
```

Re-running the installer upgrades/repairs in place (idempotent).

## After install

```bash
export PATH="$HOME/.local/bin:$PATH"
# or: source ~/.autonomous-researcher/env.sh

ar-download-models          # if you used --no-models
ar-start-bots               # needs GGUFs + enough RAM/VRAM
ar-run "What changed in Python 3.13?"
ar-serve                    # http://127.0.0.1:8800
```

SearXNG listens on `http://127.0.0.1:8888` after a successful install.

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
| Linux / macOS (Python package) | `autonomous-researcher-<version>.tar.gz` |
| Linux x86_64 (alternate name) | `autonomous-researcher-*-linux-x86_64.tar.gz` |

## Ports (defaults)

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

## Product site

[https://keepdevops.github.io/autonomous-researcher/](https://keepdevops.github.io/autonomous-researcher/)
