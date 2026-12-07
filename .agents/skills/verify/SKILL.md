---
name: verify
description: "Verify local-ai@agent.service (llama.cpp b12864 on WSL2 Ubuntu, RTX 3060 12GB) across its OpenAI-compatible HTTP surface (http://127.0.0.1:9931) and Windows PowerShell 5.1 / WSL2 systemd lifecycle scripts. Use before merging config/script/model changes, after deployment or rollback, or whenever you must prove preflight isolation, auth, inference, SSE cancel slot release, and VRAM cleanup."
---

# Verify `local-ai@agent.service`

Run all commands from the repository root in **Windows PowerShell 5.1** (chain with `;`, never `&&`/`||`; quote paths with spaces).

## Surface & Overview

- **Primary surface (HTTP API):** `/opt/local-ai/current/llama-server` (`llama.cpp` `b12864`, CUDA 13.5, `manifest/runtime.lock.json`) managed by WSL2 Ubuntu system unit `local-ai@agent.service` (`/etc/systemd/system/local-ai@.service`, `systemd/local-ai@.service`; not a `--user` unit), bound strictly to `http://127.0.0.1:9931` (OpenAI SDK base `http://127.0.0.1:9931/v1`).
  - Endpoints: `GET /health` (no auth), `GET /v1/models`, `POST /v1/chat/completions` (non-stream, SSE stream, `--jinja` tool calling, `reasoning_content`), `POST /v1/completions`, `GET /slots`. Web UI is off (`--no-webui`); CORS is `--cors-origins localhost`.
  - Active config (`profiles/agent.env` -> `/etc/local-ai/agent.env`): alias `local-coder-agent`, model `/var/lib/local-ai/models/active-agent.gguf` (`Qwen3.5-9B-Q6_K.gguf`), `-c 32768`, `-np 1` (slot `0` only), `-ctk q8_0 -ctv q8_0`, `--cache-ram 4096`, `--timeout 300`, `LOCAL_AI_MIN_FREE_VRAM_MIB=9500`.
  - Auth: Bearer token from `/etc/local-ai/api.key` (`0640 root:local-ai`, >= 32 printable chars, loaded via `--api-key-file`). All endpoints except `/health` require `Authorization: Bearer <key>` and return `401` otherwise.
- **Secondary surface (CLI):** Windows scripts `scripts/windows/{start-session,smoke-test,stop-session,update-wslconfig}.ps1` and WSL2 scripts `scripts/wsl/{preflight,sanitize-wsl,benchmark}.sh`.
- **IPv4 loopback rule:** Always use `127.0.0.1`, never `localhost` (`wslrelay.exe` forwards IPv4 `127.0.0.1` only; `localhost` can resolve to `::1` and fail).
- **Feature map:** Read [features/README.md](features/README.md) for the maintained feature index, journeys, and gotchas.

## Isolate

- **Single GPU hardware limit:** This host has **ONLY ONE GPU: NVIDIA GeForce RTX 3060 12GB** (`12288 MiB`). `agent` requires `LOCAL_AI_MIN_FREE_VRAM_MIB=9500` (~`7.3 GiB` model allocation / ~`7.9 GiB` total live observed VRAM, up to `~8380 MiB` budget ceiling in `manifest/models.lock.json` at 32K ctx, `-ngl 999`, `--fit off`).
- **NEVER run two overlapping GPU sessions.** Running two `llama-server` processes (e.g., `local-ai@agent.service` on `9931` alongside `scripts/wsl/benchmark.sh` on `19931` or future `local-ai@fim.service` on `9932`) will fail preflight (`exit 10`) or OOM.
- **Mandatory pre-launch gate:** Before `Launch`, **Doctor (Mode A)** MUST check:
  1. Port `9931` (`local-ai@agent.service`) on Windows and WSL2.
  2. Port `19931` (default `scripts/wsl/benchmark.sh` server port) on Windows and WSL2.
  3. Any running `llama-server` process (`pgrep -af llama-server`) and any active `local-ai@*.service` unit in WSL2.
- **Refuse to double-launch:** If port `9931`, port `19931`, any `llama-server` process, or any `local-ai@*.service` unit is active, **STOP and refuse to start a second session**. Do not rely on `start-session.ps1` (it silently exits `0` when `/health` is already `200`).
- `profiles/fim.env.example` (port `9932`) is a v1.1 placeholder; never start it alongside `agent`.

## Doctor

Doctor is **strictly read-only**. Run **Mode A** before Launch; run **Mode B** after Launch or when diagnosing a live instance.

### Mode A: Pre-launch Clean-Host Check (BEFORE Launch)

```powershell
# Keep Continue in PS 5.1 so wsl.exe stderr on non-zero exit (preflight.sh / sanitize-wsl.sh)
# does not raise a terminating NativeCommandError before printing exit codes.
$ErrorActionPreference = 'Continue'

# (a) Ports 9931 and 19931 listeners on Windows and WSL2 (must be empty)
Get-NetTCPConnection -LocalPort 9931,19931 -State Listen -ErrorAction SilentlyContinue |
    Select-Object LocalAddress, LocalPort, State, OwningProcess
wsl.exe -d Ubuntu -u root -- ss -tlnp '( sport = :9931 or sport = :19931 )'

# (b) Running llama-server processes and systemd units (expect PGREP_EXIT=1, units inactive/exit 3)
wsl.exe -d Ubuntu -u root -- pgrep -af llama-server
Write-Output "PGREP_EXIT=$LASTEXITCODE"
wsl.exe -d Ubuntu -u root -- systemctl is-active local-ai@agent.service local-ai@fim.service
Write-Output "SYSTEMCTL_ACTIVE_EXIT=$LASTEXITCODE"
wsl.exe -d Ubuntu -u root -- systemctl list-units 'local-ai@*' --all --no-pager

# (c) Symlinks, GPU VRAM, WSL hygiene, and fail-closed preflight
wsl.exe -d Ubuntu -u root -- ls -la /opt/local-ai/current /var/lib/local-ai/models/active-agent.gguf /etc/local-ai/agent.env /etc/local-ai/api.key
nvidia-smi.exe --query-gpu=name,memory.total,memory.used,memory.free --format=csv
wsl.exe -d Ubuntu -u root -- /usr/lib/wsl/lib/nvidia-smi --query-gpu=name,memory.total,memory.used,memory.free --format=csv
powershell -ExecutionPolicy Bypass -File scripts/windows/update-wslconfig.ps1 -CheckOnly
Write-Output "WSLCONFIG_EXIT=$LASTEXITCODE"
wsl.exe -d Ubuntu -u root -- bash scripts/wsl/sanitize-wsl.sh --check
Write-Output "SANITIZE_EXIT=$LASTEXITCODE"
wsl.exe -d Ubuntu -u root -- bash scripts/wsl/preflight.sh agent
Write-Output "PREFLIGHT_EXIT=$LASTEXITCODE"
```

**Mode A pass criteria:** zero listeners on `9931`/`19931`, `PGREP_EXIT=1`, `local-ai@*` inactive, `WSLCONFIG_EXIT=0`, `SANITIZE_EXIT=0`, and `PREFLIGHT_EXIT=0` (`preflight OK: role=agent port=9931 free_vram_mib=...` >= `9500`). If `preflight.sh agent` exits `11` (e.g., `snap.ollama.listener.service` active), **do not launch** — report or explicitly remediate (`sanitize-wsl.sh --apply` with root) and re-run Mode A.

> **Gotcha:** `scripts/wsl/preflight.sh agent` (deployed at `/opt/local-ai/scripts/preflight.sh`) requires port `9931` to be **free**. It passes only in Mode A (stopped) and exits `11` when the service is already running.

### Mode B: Live-Instance Readiness Check (AFTER Launch)

```powershell
# (a) Single 127.0.0.1:9931 listener only; port 19931 free
Get-NetTCPConnection -LocalPort 9931,19931 -State Listen -ErrorAction SilentlyContinue |
    Select-Object LocalAddress, LocalPort, State, OwningProcess
wsl.exe -d Ubuntu -u root -- ss -tlnp '( sport = :9931 or sport = :19931 )'

# (b) Active unit, single llama-server process, live VRAM
wsl.exe -d Ubuntu -u root -- systemctl is-active local-ai@agent.service
wsl.exe -d Ubuntu -u root -- pgrep -af llama-server
nvidia-smi.exe --query-gpu=name,memory.total,memory.used,memory.free --format=csv

# (c) Probe /health (no auth), /v1/models (auth), /slots (auth) without printing api.key
$rawKey = & wsl.exe -d Ubuntu -u root -- cat /etc/local-ai/api.key 2>$null
if ($LASTEXITCODE -ne 0 -or -not $rawKey) { throw 'Cannot read /etc/local-ai/api.key' }
$apiKey = (($rawKey | Out-String) -replace '\x00', '').Trim()
$headers = @{ Authorization = "Bearer $apiKey" }
try {
    $health = Invoke-RestMethod -Method Get -Uri 'http://127.0.0.1:9931/health'
    Write-Output ("HEALTH=" + ($health | ConvertTo-Json -Compress))
    $models = Invoke-RestMethod -Method Get -Uri 'http://127.0.0.1:9931/v1/models' -Headers $headers
    Write-Output ("MODELS=" + (($models.data | Select-Object -ExpandProperty id) -join ','))
    $slots = Invoke-RestMethod -Method Get -Uri 'http://127.0.0.1:9931/slots' -Headers $headers
    Write-Output ("SLOTS=" + ($slots | Select-Object id, is_processing | ConvertTo-Json -Compress))
}
finally {
    Remove-Variable -Name rawKey, apiKey, headers -ErrorAction SilentlyContinue
}
```

**Mode B pass criteria:** only `127.0.0.1:9931` listening (nothing on `19931`), `systemctl is-active` = `active`, one `/opt/local-ai/current/llama-server` PID, `HEALTH={"status":"ok"}`, `MODELS` includes `local-coder-agent`, and `SLOTS` shows slot `0` with `"is_processing":false`.

## Launch

Run only after **Doctor Mode A** passes cleanly:

```powershell
powershell -ExecutionPolicy Bypass -File scripts/windows/start-session.ps1 -Role agent -TimeoutSec 60
```

- **Flags & defaults:** `-Role 'agent'` (`agent -> 9931`, `fim -> 9932`), `-TimeoutSec 60` (use `120` on cold disk load if exit `13`), `-Port 0` (auto-mapped from `-Role`), `-WslExe 'wsl.exe'`.
- **Behavior:** Starts `local-ai@agent.service` (`ExecStartPre=/opt/local-ai/scripts/preflight.sh agent` then `llama-server`), polls `GET /health` every `500 ms` (2s timeout), and exits `0` on `{"status":"ok"}`. On timeout it stops the unit, dumps 20 `journalctl` lines, and exits `13`. On preflight failure it exits `10`/`11`/`12`/`14`.
- **Readiness criteria (usable, not just port open):**
  1. `start-session.ps1` exits `0` (`GET /health` -> `200`, `{"status":"ok"}`).
  2. **Doctor Mode B** passes (`127.0.0.1:9931` only, authenticated `GET /v1/models` lists `local-coder-agent`, `GET /slots` slot `0` idle).
  3. Real inference succeeds (`POST /v1/chat/completions` returns `200` with valid `choices[0].message`) in **Drive**.
- **Teardown:** Always pair every Launch with [Cleanup](#cleanup) (`stop-session.ps1 -Role agent`), including after failed runs.

## Drive

Follow [features/README.md](features/README.md) to cover all relevant mapped user-facing features.

### 1. Standard Smoke Harness (`scripts/windows/smoke-test.ps1`)

```powershell
powershell -ExecutionPolicy Bypass -File scripts/windows/smoke-test.ps1 -Port 9931
```

Defaults: `-Port 9931`, `-WslExe 'wsl.exe'`, `-Alias 'local-coder-agent'`, `-CancelBudgetMs 500`. Verifies:
- `(a)` Listener bound strictly to `127.0.0.1:9931` (else exit `11`).
- `(b)` `GET /v1/models` returns `401` with no key and with a wrong key (else exit `11`).
- `(c)` `GET /v1/models` lists `local-coder-agent` and non-stream `POST /v1/chat/completions` returns `200` with valid `choices[0].message` (else exit `1`).
- `(d)` Streamed `POST /v1/chat/completions` aborted via `HttpWebRequest.Abort()` after 5 `data:` lines frees slot `0` (`GET /slots` `is_processing: false`) in `< 500 ms` (else exit `13`).

Expect final line `smoke-test: ALL PASS (cancel_ms=<N>)` and exit `0`. The script keeps `/etc/local-ai/api.key` in memory only and scrubs tokens from output.

### 2. Direct HTTP Probes (PowerShell 5.1)

Use for mapped features beyond `smoke-test.ps1` (`/v1/completions`, tool calling, `401`/`400` checks, raw response capture):

```powershell
$ErrorActionPreference = 'Stop'
$rawKey = & wsl.exe -d Ubuntu -u root -- cat /etc/local-ai/api.key 2>$null
if ($LASTEXITCODE -ne 0 -or -not $rawKey) { throw 'Cannot read /etc/local-ai/api.key' }
$apiKey = (($rawKey | Out-String) -replace '\x00', '').Trim()
$headers = @{ Authorization = "Bearer $apiKey" }
try {
    # 1. Negative auth check (expect HTTP 401)
    $unauth = 0
    try { $null = Invoke-WebRequest -UseBasicParsing -Method Get -Uri 'http://127.0.0.1:9931/v1/models'; $unauth = 200 }
    catch { if ($_.Exception.Response) { $unauth = [int]$_.Exception.Response.StatusCode } }
    Write-Output "UNAUTH_MODELS_HTTP=$unauth"

    # 2. Non-stream /v1/chat/completions (send UTF-8 bytes on PS 5.1; use >=256 max_tokens for Qwen3.5 reasoning_content budget)
    $chatBody = @{ model = 'local-coder-agent'; temperature = 0.1; max_tokens = 256; stream = $false; messages = @(@{ role = 'user'; content = 'Reply with exactly: VERIFY_OK' }) } | ConvertTo-Json -Depth 5 -Compress
    $chatResp = Invoke-RestMethod -Method Post -Uri 'http://127.0.0.1:9931/v1/chat/completions' -Headers $headers -ContentType 'application/json; charset=utf-8' -Body ([Text.Encoding]::UTF8.GetBytes($chatBody))
    $chatResp | ConvertTo-Json -Depth 8

    # 3. Raw /v1/completions
    $compBody = @{ model = 'local-coder-agent'; prompt = 'def add(a: int, b: int) -> int:'; temperature = 0.1; max_tokens = 32; stream = $false } | ConvertTo-Json -Depth 3 -Compress
    $compResp = Invoke-RestMethod -Method Post -Uri 'http://127.0.0.1:9931/v1/completions' -Headers $headers -ContentType 'application/json; charset=utf-8' -Body ([Text.Encoding]::UTF8.GetBytes($compBody))
    $compResp | ConvertTo-Json -Depth 6

    # 4. Confirm slot 0 idle
    (Invoke-RestMethod -Method Get -Uri 'http://127.0.0.1:9931/slots' -Headers $headers) | Select-Object id, is_processing | ConvertTo-Json -Compress
}
finally {
    Remove-Variable -Name rawKey, apiKey, headers -ErrorAction SilentlyContinue
}
```

- **Qwen3.5 reasoning token budget:** `llama-server` separates `<think>` traces into `reasoning_content` (`--reasoning-format auto`). Keep `max_tokens >= 256` on chat probes so `reasoning_content` does not exhaust the budget (`finish_reason: "length"`, empty `content: ""`).
- **PS 5.1 SSE cancel caveat:** Never test SSE cancel with `Invoke-RestMethod` (buffers entire stream) or `HttpClient.Dispose()` (delayed close); use `smoke-test.ps1` or `[System.Net.HttpWebRequest]::Abort()` (`clients/generic-openai/client-contract.md`).
- **Benchmark harness note:** Offline `benchmark.sh --list-scenarios` / `--score-response` do not touch the GPU. Full live `benchmark.sh` launches `llama-server` on port `19931` — **NEVER run it while `local-ai@agent.service` is active**.

## Evidence

Save all proof artifacts in the gitignored directory `.audit/verify/<run-id>/`, where `<run-id>` is a UTC timestamp:
`$runDir = Join-Path '.audit\verify' ((Get-Date).ToUniversalTime().ToString('yyyyMMdd-HHmmssZ'))`

| Artifact | Contents |
| :--- | :--- |
| `01-doctor-prelaunch.txt` | Doctor Mode A output + exit codes: `9931`/`19931` listeners (Windows + WSL), `pgrep`, `systemctl`, `nvidia-smi` baseline, `update-wslconfig.ps1 -CheckOnly`, `sanitize-wsl.sh --check`, `preflight.sh agent`. |
| `02-launch.txt` | `start-session.ps1` command, stdout/stderr, elapsed time, exit code. |
| `03-doctor-live.txt` | Doctor Mode B output: `127.0.0.1:9931` listener, `systemctl is-active`, `pgrep`, live `nvidia-smi`, `/health`, `/v1/models`, `/slots`. |
| `04-smoke-test.txt` | Full stdout/stderr and exit code of `scripts/windows/smoke-test.ps1 -Port 9931` (including `cancel_ms`). |
| `05-drive-http.json` | Raw JSON responses and HTTP statuses for any additional direct HTTP / feature-map probes run. |
| `06-cleanup.txt` | `stop-session.ps1 -Role agent` stdout/stderr, exit code, and reported VRAM freed MiB. |
| `07-post-cleanup-check.txt` | Post-cleanup checks: `9931`/`19931` closed, `pgrep` empty (`exit 1`), `systemctl` `inactive` (`exit 3`), `nvidia-smi` baseline restored, and `Get-ChildItem $runDir` proving evidence survived. |
| `journal-tail.txt` | `journalctl -u local-ai@agent -n 50 --no-pager` (mandatory on failure; recommended always). |

**Proof standards & secret hygiene:**
- **Never write secrets:** Never print or store `/etc/local-ai/api.key` or raw `Bearer` tokens; scrub to `Bearer ***`.
- **Real user path only:** Drive `127.0.0.1:9931` through `wslrelay.exe` -> `local-ai@agent.service` -> `llama-server` on the real RTX 3060; never mock the service.
- **Action + state + side effects:** Capture HTTP responses alongside `systemctl`, socket binding, VRAM allocation/release, and slot `0` release time.
- **No weakened assertions:** On failure, capture `journal-tail.txt`, run Cleanup, and report the root cause. Verify check-only modes (`-CheckOnly`, `--check`, `preflight.sh`) did not mutate state.

## Cleanup

Always run Cleanup after verification **and after any failed run**:

```powershell
# 1. Stop the exact service unit started by this run
powershell -ExecutionPolicy Bypass -File scripts/windows/stop-session.ps1 -Role agent
Write-Output "STOP_EXIT=$LASTEXITCODE"

# 2. Confirm ports 9931 & 19931 closed, llama-server gone, unit inactive, VRAM freed
Get-NetTCPConnection -LocalPort 9931,19931 -State Listen -ErrorAction SilentlyContinue |
    Select-Object LocalAddress, LocalPort, State, OwningProcess
wsl.exe -d Ubuntu -u root -- ss -tlnp '( sport = :9931 or sport = :19931 )'
wsl.exe -d Ubuntu -u root -- pgrep -af llama-server
Write-Output "PGREP_EXIT=$LASTEXITCODE"
wsl.exe -d Ubuntu -u root -- systemctl is-active local-ai@agent.service
Write-Output "SYSTEMCTL_ACTIVE_EXIT=$LASTEXITCODE"
nvidia-smi.exe --query-gpu=name,memory.total,memory.used,memory.free --format=csv

# 3. Confirm evidence survived teardown
Get-ChildItem -LiteralPath $runDir | Select-Object Name, Length, LastWriteTime
```

- **Targeted stop only:** `stop-session.ps1 -Role agent` stops `local-ai@agent.service` and waits up to `-TimeoutSec 10` for `/opt/local-ai/current/llama-server.*agent` to exit. **NEVER blindly kill by process name** (`pkill -9`, `killall`, `wsl --shutdown`); WSL2 runs preserved services (`postgresql@18-main`, `redis-server`).
- **Preserve evidence (CRITICAL):** **Cleanup MUST NEVER delete `.audit/` or `.audit/verify/<run-id>/`.** Confirm evidence files remain intact via `Get-ChildItem` after stopping the service.

## Helpers

All helpers are existing repo scripts (invoke from repo root):

| Script | Purpose | Exact PowerShell 5.1 / WSL Invocation | Expected Exit |
| :--- | :--- | :--- | :--- |
| `scripts/windows/update-wslconfig.ps1` | Read-only `.wslconfig` check | `powershell -ExecutionPolicy Bypass -File scripts/windows/update-wslconfig.ps1 -CheckOnly` | `0` (`11` non-compliant) |
| `scripts/wsl/sanitize-wsl.sh` | Audit forbidden WSL units (`snap.ollama.listener`, `cloudflared`, `ssh`) | `wsl.exe -d Ubuntu -u root -- bash scripts/wsl/sanitize-wsl.sh --check` | `0` (`11` violation) |
| `scripts/wsl/preflight.sh` | Pre-launch gate (schema, `127.0.0.1`, free `9931`, no forbidden units, model/`api.key`, `/dev/dxg`, VRAM >= 9500 MiB); deployed at `/opt/local-ai/scripts/preflight.sh` | `wsl.exe -d Ubuntu -u root -- bash scripts/wsl/preflight.sh agent` | `0` when stopped |
| `scripts/windows/start-session.ps1` | Start `local-ai@agent.service`, wait for `/health` `200` | `powershell -ExecutionPolicy Bypass -File scripts/windows/start-session.ps1 -Role agent -TimeoutSec 60` | `0` |
| `scripts/windows/smoke-test.ps1` | E2E loopback, `401` auth, `/v1/models`, chat completion, SSE cancel `< 500 ms` | `powershell -ExecutionPolicy Bypass -File scripts/windows/smoke-test.ps1 -Port 9931` | `0` |
| `scripts/windows/stop-session.ps1` | Stop `local-ai@agent.service`, verify exit, report VRAM freed | `powershell -ExecutionPolicy Bypass -File scripts/windows/stop-session.ps1 -Role agent` | `0` |
| `scripts/wsl/benchmark.sh` | Offline scenario list/scoring; live run uses port `19931` (**only when `agent` is stopped**) | `wsl.exe -d Ubuntu -- bash scripts/wsl/benchmark.sh --list-scenarios` | `0` |
| `journalctl` | Last 50 service log lines (`preflight.sh` + `llama-server`) | `wsl.exe -d Ubuntu -u root -- journalctl -u local-ai@agent -n 50 --no-pager` | `0` |

### Standardized Exit Codes

| Code | Meaning | Typical Cause |
| :--- | :--- | :--- |
| `0` | Success | Check passed or target state reached. |
| `10` | GPU / VRAM / disk | `/dev/dxg` error, `nvidia-smi` failure, or free VRAM `< 9500 MiB`. |
| `11` | Network / auth / forbidden unit | Port `9931` busy or non-loopback, missing `401`, active `snap.ollama.listener`/`cloudflared`/`ssh`, or bad `.wslconfig`. |
| `12` | Args / schema / SHA-256 | Bad flags, CR/NUL or invalid keys in `.env`, checksum/license error. |
| `13` | Timeout / slow cancel | `/health` not ready within `-TimeoutSec` or slot `0` release `>= 500 ms`. |
| `14` | Missing file / permission | Missing root/groups, missing model/env, or `api.key` missing / `< 32` chars. |
| `1` | Runtime / HTTP error | Unexpected HTTP status, invalid completion, or stop timeout. |
