# autonomous-researcher

A fully local research agent. Ask a question; a local LLM (served by llama.cpp over its OpenAI-compatible `/v1` API) searches the web, reads pages, and writes a cited Markdown report. Web search runs through a local SearXNG instance. No cloud LLM APIs are required.

**Product site:** [https://keepdevops.github.io/autonomous-researcher/](https://keepdevops.github.io/autonomous-researcher/)

This repository holds the public website and installation material. Runnable packages are published under [Releases](https://github.com/keepdevops/autonomous-researcher/releases). Application source is not included here.

## Install

Quick install on Linux when a matching release asset is published:

```bash
curl -fsSL https://raw.githubusercontent.com/keepdevops/autonomous-researcher/main/install.sh | bash
```

Or download a package from [Releases](https://github.com/keepdevops/autonomous-researcher/releases). Full steps: [INSTALL.md](INSTALL.md).

## System requirements

- Python 3.11+ (`tomllib` is required for Plan A config)
- llama.cpp `llama-server` binary (`llama_binary` in `config/roles.local.toml`, or `LLAMA_BINARY`)
- Plan A GGUF models listed in the package `config/roles.toml` / `config/models.json` (under `MODEL_DIR`, default `~/test-llama/models`)
- Docker for SearXNG on `:8888` (YaCy on `:8090` is optional)
- Web UI on `:8800` when using `ar-serve`
- Legacy mode only: a single GGUF via `ar-start-llm` on `:8081`

See [INSTALL.md](INSTALL.md) for install options and startup commands.

## License

[Apache License 2.0](LICENSE). Copyright 2026 Bret Kuhne, Coficube LLC.
