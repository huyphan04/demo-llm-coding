# Session lifecycle and preflight isolation

On-demand session lifecycle lets a user safely start `local-ai@agent.service` on the single RTX 3060 12GB GPU after fail-closed preflight checks pass, inspect service logs on failure, and stop the session cleanly to reclaim VRAM when finished.

## Sub-features

- `lifecycle-gpu-guard` confirms ports `9931`, `19931`, and any `llama-server` process are absent before starting so two GPU sessions never overlap.
- `lifecycle-preflight` validates `/etc/local-ai/agent.env`, `/etc/local-ai/api.key`, active GGUF file, `/dev/dxg`, free VRAM (>= `9500` MiB), loopback port `9931`, and stopped forbidden services (`cloudflared.service`, `snap.ollama.listener.service`, `ssh.socket`, `ssh.service`).
- `lifecycle-start` boots `local-ai@agent.service` via `start-session.ps1` and waits until `http://127.0.0.1:9931/health` returns HTTP `200` `{"status":"ok"}`.
- `lifecycle-start-idempotent` reports `already healthy` and exits `0` without restarting when invoked against a healthy running session.
- `lifecycle-stop` stops `local-ai@agent.service` via `stop-session.ps1`, confirms `llama-server` exits within `10` seconds, and reports freed VRAM.
- `lifecycle-logs` inspects `journalctl -u local-ai@agent` to diagnose standardized exit codes `10` through `14`.

## How to get to it (user POV)

- Run preflight directly in WSL2 Ubuntu: `wsl.exe -d Ubuntu -u root -- /opt/local-ai/scripts/preflight.sh agent` (automatically run as `ExecStartPre` on service start).
- Start a session from Windows PowerShell 5.1 at repo root: `powershell -ExecutionPolicy Bypass -File scripts/windows/start-session.ps1 -Role agent -TimeoutSec 60`.
- Stop a session from Windows PowerShell 5.1 at repo root: `powershell -ExecutionPolicy Bypass -File scripts/windows/stop-session.ps1 -Role agent`.
- Inspect service logs from Windows PowerShell 5.1: `wsl.exe -d Ubuntu -u root -- journalctl -u local-ai@agent -n 50 --no-pager`.

## Driving it with local-ai harness

Preconditions:

- Host has one NVIDIA GeForce RTX 3060 12GB GPU and WSL2 `Ubuntu` is installed and running.
- Evidence directory is initialized (UTC, matching `../SKILL.md`): `$runId = (Get-Date).ToUniversalTime().ToString('yyyyMMdd-HHmmssZ'); $runDir = ".audit/verify/$runId"; New-Item -ItemType Directory -Force -Path $runDir | Out-Null`.
- `local-ai@agent.service` is deployed (`disabled` in `systemd`) with `/etc/local-ai/agent.env`, `/etc/local-ai/api.key`, and `/var/lib/local-ai/models/active-agent.gguf`.

- **Single-GPU isolation check (pre-launch).** Verify no competing listener or `llama-server` occupies the RTX 3060 before starting. Run `Get-NetTCPConnection -LocalPort 9931,19931 -ErrorAction SilentlyContinue; wsl.exe -d Ubuntu -u root -- ss -H -tln 'sport = :9931 or sport = :19931'; wsl.exe -d Ubuntu -u root -- pgrep -af llama-server; nvidia-smi.exe --query-gpu=name,memory.total,memory.used,memory.free --format=csv`. All port and `pgrep` checks return empty, and `memory.free` is at least `9500` MiB. If ANY listener on `9931`/`19931` or any `llama-server` process is present, STOP and do not launch a second session.
- **Run fail-closed preflight.** Execute the exact `ExecStartPre` check read-only before starting the unit. Run `wsl.exe -d Ubuntu -u root -- /opt/local-ai/scripts/preflight.sh agent 2>&1 | Tee-Object -FilePath "$runDir/preflight.txt"; $LASTEXITCODE`. Exit code is `0` and stdout prints `preflight OK: role=agent port=9931 free_vram_mib=<N>` with `<N> >= 9500`.
- **Start on-demand session.** Launch `local-ai@agent.service` through the Windows wrapper. Run `powershell -ExecutionPolicy Bypass -File scripts/windows/start-session.ps1 -Role agent -TimeoutSec 60 2>&1 | Tee-Object -FilePath "$runDir/start-session.txt"; $LASTEXITCODE`. Exit code is `0` and output matches `OK: local-ai@agent.service healthy at http://127.0.0.1:9931/health after <X>s`.
- **Confirm live unit and GPU allocation.** Check `systemd` state and VRAM after startup. Run `wsl.exe -d Ubuntu -u root -- systemctl is-active local-ai@agent.service; nvidia-smi.exe --query-gpu=memory.used,memory.free --format=csv`. Unit state is `active` and `memory.used` rises to reflect the loaded `Qwen3.5-9B-Q6_K.gguf` model (~8.4 GiB plus desktop baseline).
- **Verify idempotent start.** Re-run `powershell -ExecutionPolicy Bypass -File scripts/windows/start-session.ps1 -Role agent -TimeoutSec 60 2>&1 | Tee-Object -FilePath "$runDir/start-idempotent.txt"; $LASTEXITCODE`. Exit code is `0` and output matches `OK: local-ai@agent.service already healthy at http://127.0.0.1:9931/health (<X>s)` without restarting the unit.
- **Stop session and reclaim VRAM.** Tear down the unit started by this run. Run `powershell -ExecutionPolicy Bypass -File scripts/windows/stop-session.ps1 -Role agent 2>&1 | Tee-Object -FilePath "$runDir/stop-session.txt"; $LASTEXITCODE`. Exit code is `0` and output prints `OK: local-ai@agent.service stopped. VRAM freed: <N> MiB (before <B>, after <A>).`.
- **Confirm clean post-stop state and log capture.** Verify no residual process or listener remains and archive the journal tail. Run `Get-NetTCPConnection -LocalPort 9931,19931 -ErrorAction SilentlyContinue; wsl.exe -d Ubuntu -u root -- pgrep -af llama-server; wsl.exe -d Ubuntu -u root -- journalctl -u local-ai@agent -n 50 --no-pager | Out-File -Encoding utf8 "$runDir/journal-tail.txt"`. Port and `pgrep` outputs are empty, and `journal-tail.txt` shows clean start and stop entries.
- **Proof.** Confirm all captured artifacts (`preflight.txt`, `start-session.txt`, `start-idempotent.txt`, `stop-session.txt`, `journal-tail.txt`) exist and are non-empty under `.audit/verify/<run-id>/` after Cleanup completes (`Get-ChildItem -LiteralPath $runDir`).

## Gotchas

- **Single RTX 3060 12GB VRAM exclusivity:** Never start `local-ai@agent.service` while `benchmark.sh` (port `19931`), `local-ai@fim.service` (port `9932`), or any standalone `llama-server` is running. Overlapping loads will fail with exit `10` (free VRAM < `9500` MiB) or trigger CUDA OOM.
- **Standardized exit codes (`10`..`14`):** `10` = GPU/`/dev/dxg`/VRAM `< 9500` MiB; `11` = port `9931` busy, non-loopback host, or forbidden service (`cloudflared.service`, `snap.ollama.listener.service`, `ssh.socket`, `ssh.service`) active; `12` = `.env` schema error or CRLF `\r` byte; `13` = `/health` did not return `200` within `-TimeoutSec` (note: `start-session.ps1` automatically calls `systemctl stop` on timeout); `14` = missing/unreadable `.env`, GGUF, or `api.key` `< 32` chars.
- **Cold disk load time:** Loading `Qwen3.5-9B-Q6_K.gguf` (7.46 GB) from cold disk on WSL2 can exceed `60` seconds; pass `-TimeoutSec 120` if a cold boot hits exit `13` while `journalctl` shows normal weight loading.
- **`systemd` restart prevention:** `local-ai@.service` sets `RestartPreventExitStatus=10 11 12 14`, so preflight failures stop cleanly instead of crash-looping, but repeated manual starts within `60` seconds can hit `StartLimitBurst=3` (`systemctl reset-failed local-ai@agent.service` clears it after fixing the root cause).
- **Safe teardown only:** Always stop via `scripts/windows/stop-session.ps1 -Role agent`; never kill by generic process name or delete `.audit/` evidence during cleanup.
