# Local AI (`local-ai@agent.service`) verification map

This directory is the maintained source for verifying the user-facing behavior of `local-ai@agent.service` (`llama.cpp` `b12864` serving `local-coder-agent` at `http://127.0.0.1:9931/v1` on WSL2 Ubuntu with an NVIDIA GeForce RTX 3060 12GB). Read [../SKILL.md](../SKILL.md) for the full Doctor, Launch, Drive, Evidence, and Cleanup workflow, then use the matching feature file below as the step-by-step recipe.

## Harness summary

- **Primary surface:** OpenAI-compatible HTTP API at `http://127.0.0.1:9931` (`/health`, `/v1/models`, `/v1/chat/completions`, `/v1/completions`, `/slots`) managed by Windows PowerShell 5.1 lifecycle scripts calling WSL2 Ubuntu `systemd` (`local-ai@agent.service`).
- **Lifecycle scripts:** `scripts/windows/start-session.ps1`, `scripts/windows/smoke-test.ps1`, and `scripts/windows/stop-session.ps1` (run from repo root on Windows PowerShell 5.1).
- **WSL2 gates & tooling:** `/opt/local-ai/scripts/preflight.sh` (`scripts/wsl/preflight.sh`) as fail-closed `ExecStartPre`, `journalctl -u local-ai@agent`, and `scripts/wsl/benchmark.sh` (offline scenario/scorer checks plus exclusive-GPU benchmark on port `19931`).
- **Evidence root:** `.audit/verify/<run-id>/` (gitignored under `.audit/`). Cleanup stops only the service started by the verification run and MUST NEVER delete `.audit/` evidence.

## Baseline preconditions

- Confirm single-GPU isolation BEFORE launching: this host has ONE GPU (RTX 3060 12GB). Run the pre-launch Doctor checks from [../SKILL.md](../SKILL.md) to verify ports `9931` and `19931` have no listeners on Windows or WSL2 and `pgrep -af llama-server` in WSL2 `Ubuntu` returns nothing. Never launch a second overlapping GPU session.
- Confirm WSL2 `Ubuntu` is reachable (`wsl.exe -d Ubuntu -u root -- true`), `/etc/local-ai/agent.env` and `/etc/local-ai/api.key` (>= 32 chars) exist, `/var/lib/local-ai/models/active-agent.gguf` points to a valid GGUF (`Qwen3.5-9B-Q6_K.gguf`), and free VRAM is at least `9500` MiB.
- Set a unique UTC run folder matching [../SKILL.md](../SKILL.md): `$runId = (Get-Date).ToUniversalTime().ToString('yyyyMMdd-HHmmssZ'); $runDir = ".audit/verify/$runId"; New-Item -ItemType Directory -Force -Path $runDir | Out-Null`.
- Always use numeric IPv4 `127.0.0.1` (never `localhost`, which can resolve to IPv6 `::1` on Windows 10 WSL2 NAT).
- Never drive a GPU service instance that was already running outside this verification run unless explicitly instructed to inspect a live session read-only.

## Driving conventions

- Start every live API recipe from a clean `local-ai@agent.service` session launched by `scripts/windows/start-session.ps1 -Role agent -TimeoutSec 60` unless its preconditions explicitly call for a stopped state.
- Use Windows PowerShell 5.1 syntax (`;` instead of `&&`, check `$LASTEXITCODE`, send UTF-8 byte arrays with `[System.Text.Encoding]::UTF8.GetBytes(...)` for JSON POST bodies).
- Read `/etc/local-ai/api.key` into memory only, never print the raw key or `Authorization: Bearer` header to stdout/stderr or evidence files, and clear key variables in a `finally` block.
- Keep `-np 1` concurrency in mind: send one inference request at a time against slot `0`.
- Always run `scripts/windows/stop-session.ps1 -Role agent` when done (even on test failure) so VRAM and port `9931` are released, while preserving `.audit/verify/<run-id>/`.

## Proof and skip reporting

- Capture both the user action (command, HTTP request target/method, parameters) and the resulting state (status code, response JSON/SSE transcript, exit code, port/VRAM snapshot) under `.audit/verify/<run-id>/`.
- Redact any Bearer token before writing artifacts; `smoke-test.ps1` scrubs the key automatically.
- Record the feature ID (`<file>#<sub-feature>`) and entry point used alongside every artifact.
- Report an unreachable or unexercised path (such as `fim` on port `9932` in v1.0 or full multi-round GPU benchmarks when running a quick smoke pass) with the attempted command and the unmet precondition.
- Never report a skipped entry point as verified through a different path.

## Feature entry contract

Each feature file starts with an H1 title and one paragraph describing the user-visible behavior. It then uses exactly four H2 sections in this order:

1. `Sub-features` lists short IDs with one line for each behavior.
2. `How to get to it (user POV)` lists every user entry point.
3. `Driving it with local-ai harness` starts with `Preconditions:` and uses labeled bullets pairing each user action with an exact command and observable result, plus `.audit/verify/<run-id>/` proof capture.
4. `Gotchas` lists real caveats from this repo, single-GPU VRAM exclusivity, and Windows/WSL2 quirks.

## Features

| Feature | File | Surface / Endpoints / Scripts | Scope |
| :--- | :--- | :--- | :--- |
| Session lifecycle & preflight isolation | [session-lifecycle.md](./session-lifecycle.md) | `preflight.sh`, `start-session.ps1`, `stop-session.ps1`, `journalctl` | Single-GPU guard (`9931`, `19931`, `llama-server`), fail-closed `ExecStartPre`, on-demand start/stop, VRAM reclamation |
| Health, auth & model discovery | [health-and-model-discovery.md](./health-and-model-discovery.md) | `GET /health`, `GET /v1/models`, `GET /slots`, `127.0.0.1:9931` | Readiness gating, loopback-only bind, `401` auth enforcement, immutable `local-coder-agent` alias, `--no-webui` & CORS |
| Chat/text completions, streaming & cancellation | [chat-completions-and-streaming.md](./chat-completions-and-streaming.md) | `POST /v1/chat/completions`, `POST /v1/completions`, `GET /slots`, `smoke-test.ps1` | Non-stream JSON, SSE streaming, tool-calling & `reasoning_content`, `400` parameter guards, `< 500 ms` cancel slot release |
| Client contract, benchmark & FIM constraints | [benchmark-and-client-integration.md](./benchmark-and-client-integration.md) | `clients/*`, `benchmark.sh`, `profiles/fim.env.example`, `manifest/*.lock.json` | OpenAI SDK / Antigravity IDE contract, offline S1..S5 scenario/scorer checks, exclusive port `19931` benchmark, v1.1 FIM reserve limits |
