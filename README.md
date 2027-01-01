# autonomous-researcher

A fully local research agent. Ask a question; a local LLM (served by llama.cpp over its OpenAI-compatible `/v1` API) searches the web, reads pages, and writes a cited Markdown report. Web search runs through a local SearXNG instance. No cloud LLM APIs are required.

**Product site:** [https://keepdevops.github.io/autonomous-researcher/](https://keepdevops.github.io/autonomous-researcher/)

This repository holds the public website and installation material. Runnable packages are published under [Releases](https://github.com/keepdevops/autonomous-researcher/releases). Application source is not included here.

## Install

One-command install (Linux x86_64/arm64, macOS arm64):

```bash
curl -fsSL https://keepdevops.github.io/autonomous-researcher/install.sh | bash
```

The installer installs missing prereqs (Python 3.11+ / venv, Docker for SearXNG, llama.cpp `llama-server`), downloads the release package, optionally fetches Plan A GGUFs (~22 GB), writes config, starts SearXNG, and adds `ar-*` launchers. Use `--yes` to skip the sudo prompt, `--no-models` to skip GGUFs.

Full steps and flags: [INSTALL.md](INSTALL.md). Releases: [github.com/keepdevops/autonomous-researcher/releases](https://github.com/keepdevops/autonomous-researcher/releases).

## System requirements

- Python 3.11+ (`tomllib` is required for Plan A config)
- llama.cpp `llama-server` (installer fetches a prebuilt binary when available)
- Plan A GGUF models from `config/models.json` (default `MODEL_DIR` under `~/.autonomous-researcher/models`)
- Docker Engine for SearXNG on `:8888` (YaCy on `:8090` is optional)
- Web UI on `:8800` when using `ar-serve`
- Legacy mode only: a single GGUF via `ar-start-llm` on `:8081`

## License

[Apache License 2.0](LICENSE). Copyright 2026 Bret Kuhne, Coficube LLC.
