# Architecture

autonomous-researcher is a research agent that runs entirely on your own
machine. You ask a question; it searches the web, reads the pages, writes a
cited markdown report, and checks each claim against its sources before
returning it. The LLM is served by llama.cpp, search goes through a local
SearXNG, and no cloud APIs are involved.

## Diagram

```mermaid
flowchart TB
    CLI["CLI<br/><code>main.py · run.sh</code>"] --> RRP
    WEB["Web UI :8800<br/><code>app.py · /api/research</code>"] --> RRP
    RRP["<code>research_engine.run_research_plan()</code>"] --> plan

    subgraph ORCH["orchestrator/ · checkpointed step graph · resumable"]
        direction LR
        plan["plan<br/>2–3 queries 🟧"] --> search["search<br/>dedupe URLs"]
        search --> ingest["ingest<br/>≤6 pages → chunks"]
        ingest --> synth["synthesize<br/>report + claims 🟧"]
        synth --> verify["verify<br/>judge each claim 🟧"]
        verify --> revise["revise<br/>drop or narrow 🟧"]
        revise --> critique["critique<br/>comment per claim"]
        critique --> finalize["finalize<br/>footer + gate"]
    end

    search --> SX["SearXNG :8888<br/>(Docker)"]
    ingest --> WWW["The web<br/>fetch · ingest/"]
    ingest --> IDX["Chunk index<br/>retrieval/ SQLite"]
    IDX --> synth
    synth --> CG["Claim graph<br/>research_graph/"]
    verify <--> CG
    revise <--> CG
    critique <--> CG
    finalize -.optional.-> QD["Qdrant memory<br/>personal-memory-agent/"]

    BOTS["per-bot llama-servers<br/>planner :8086 · synthesizer :8084<br/>verifier :8085 · embedder :8082"]
    OBS["observer/ event bus → SSE → /monitor"]
```

🟧 = the step calls a local model (its own `llama-server`, see below). Every step also
publishes start / done / phase events to `observer/`, which streams them to
the live `/monitor` page.

## Per-bot models

Each bot is a separate llama-server from the validated role table
`config/roles.toml` (lineup B). A missing, unreachable or wrong bot raises
`BotFailure` and pauses the run; no step ever falls back to another model.

| Bot | Model (Q4_K_M) | Port | Context | Used by |
|-----|----------------|------|---------|---------|
| planner | Qwen3.5 4B Instruct | `:8086` | 8k | plan |
| synthesizer | Gemma 4 26B-A4B Instruct | `:8084` | 32k, 1 slot | synthesize |
| verifier | JevK5 4B | `:8085` | 16k, 4 slots | verify |
| embedder | nomic-embed-text-v1.5 | `:8082` | 2k | ingest, retrieval |

Start them with `scripts/start-bots.sh`; it ends with `python -m agents.preflight`.

## One run, step by step

Each step's output is checkpointed. The failure policy says what happens when
that step fails: **pause** stops the run so it can be continued with
`python -m orchestrator.cli resume <run_id>`, **degrade** continues with less
data, and **skip** moves on without that step. A run paused by a retrieval failure
resumes from search: search, ingest, synthesize and every later step re-run and the
run's claim graph is cleared, so claims are never verified against a different fetch.

| # | Step | What it does | On failure |
|---|------|--------------|------------|
| 1 | Plan | The LLM turns the question into 2–3 search queries. If its JSON doesn't parse, it falls back to searching the question as written. | pause |
| 2 | Search | Each query goes to the local SearXNG instance. Duplicate URLs are dropped. | degrade |
| 3 | Ingest | Up to 6 pages are fetched, four at a time, and cut into chunks of at most 1024 tokens. If an embedding server is running on `:8082`, it picks better places to cut. Chunks also go into the SQLite index. | degrade |
| 4 | Synthesize | The run's chunks are ranked against the question (embedding cosine, or keyword overlap without an embedder) and packed whole, at most 8 per page, until `source_budget_tokens` is full. The LLM gets those chunks tagged with IDs and URLs, writes a cited markdown report, then lists its claims as JSON, each pointing at the chunk IDs and URLs that back it. | pause |
| 5 | Verify | Each claim is shown to the LLM next to its source text, found by cited chunk ID or else by cited URL, and the verifier bot returns the probability P that the source supports it. A claim with no evidence gets P = 0 without a model call. A claim below `RESEARCH_VERIFY_THRESHOLD` (default `0.75`) is unsupported. | pause |
| 6 | Revise | If any claim is below the threshold, the synthesizer gets the report and each such claim with its P and evidence, and may only drop the claim or narrow it to what the evidence says; it cannot add claims or sources. Narrowed claims keep their sources and are verified again. `RESEARCH_REVISE_ROUNDS` (default `1`, allowed `0`–`2`) bounds the rounds; it stops early once nothing is below the threshold. | pause |
| 7 | Critique | Adds a short comment to each claim in the claim graph. No model is called. | skip |
| 8 | Finalize | Adds a "Claim verification" footer listing every claim and its status, and under "Revised by the synthesizer" every claim the revise step narrowed or dropped. If every claim was dropped, the run is blocked (no claims). The probability gate ends the run with a blocked outcome (`Blocked:`) if any claim is unsupported, unless `RESEARCH_ALLOW_UNVERIFIED=1`. With `RESEARCH_PERSIST_MEMORY=1`, the report is also saved to Qdrant. | gate |

Context notes: ingest cleans web chunks (merge or drop pieces under 80 characters, drop exact repeats). Synthesis ranks chunks and fills `source_budget_tokens`. Verify re-cites a claim once when its cited chunks fail: it ranks all of the run's chunks against the claim, packs the best into the evidence budget, and on a pass the claim cites every packed chunk (shown in the footer). Statements about the sources are removed from the claims, listed in the footer as not verified, and never retried; none left means blocked.

## Ways to run it

| Command | What it does |
|---------|--------------|
| `./start-all.sh "question"` | Starts llama.cpp and SearXNG, then runs the agent once |
| `./run.sh "question"` | Runs the agent from the CLI (interactive prompt with no argument) |
| `./serve.sh` | Web UI at `127.0.0.1:8800`, live events at `/monitor` |
| `python -m orchestrator.cli resume ID` | Continues a paused run from its last checkpoint |
| `python -m observer tail` | Streams system events in the terminal |
| `python -m ingest file.pdf` | Runs the chunker on a local document |
| `RESEARCH_MODE=legacy` | Uses the original loop in `main.py`: the LLM calls search, read and write tools itself for up to 12 turns, with no verification |

## Main settings

| Variable | Default | Effect |
|----------|---------|--------|
| `RESEARCH_BOT_HOST` | `127.0.0.1` | Host of the per-bot servers (Docker: `host.docker.internal`) |
| `RESEARCH_VERIFY_THRESHOLD` | 0.75 | Minimum P(supported) for a claim |
| `MODEL_DIR` / `LLAMA_BINARY` | `~/test-llama/models` / unset | Model files; llama-server binary |
| `SEARXNG_URL` | `:8888` | Search backend |
| `RESEARCH_MAX_URLS` | 5 | Pages ingested per run (failed fetches replaced from the next hits) |
| `SEARCH_CACHE_TTL_S` / `SEARCH_MIN_INTERVAL_S` | 86400 / 1.0 | SearXNG result cache and request pacing |
| `MAX_CHUNK_TOKENS` | 1024 | Largest chunk size |
| `source_budget_tokens` (role field) | 16384 (synthesizer) | Token budget for ranked source chunks in the synthesis prompt (3 chars/token, at most 8 chunks per page) |
| `EMBED_BASE_URL` | unset | Turns on smarter chunk boundaries |
| `RESEARCH_ALLOW_UNVERIFIED` | off | Publish even with unsupported claims |
| `RESEARCH_PERSIST_MEMORY` | off | Save reports to the memory agent |
| `RESEARCH_SKIP_EVAL` | off | `1` runs (or resumes) a config with no accepted eval; the report is stamped "Config not evaluated" |
| `RESEARCH_REVISE_ROUNDS` | 1 | Revise rounds after verify (`0`-`2`) |

## The memory agent next door

`personal-memory-agent/` is a separate chat assistant that remembers past
conversations. It stores each exchange in Qdrant as a 768-d nomic embedding
plus a BM25 vector, searches both, and merges the rankings with Reciprocal Rank
Fusion. Research reports saved by step 7 can be recalled from that chat.

## Known weak spots

- **Claim parsing is fragile.** Synthesize splits the LLM output at its last
  `{`. A brace inside the report can corrupt the claim list, and the fallback is
  a single claim made from the report's opening text.
