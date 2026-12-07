# Health readiness, loopback auth, and model discovery

Health and discovery endpoints let a user confirm `local-ai@agent.service` has finished loading the GGUF model into VRAM, verify the service is bound strictly to `127.0.0.1:9931` with Bearer authentication enforced, discover the immutable `local-coder-agent` model alias, and inspect slot `0` availability.

## Sub-features

- `discovery-loopback-only` binds TCP port `9931` exclusively on IPv4 `127.0.0.1` with no wildcard (`0.0.0.0`, `::`) or LAN listeners.
- `discovery-health` serves unauthenticated `GET /health` returning `503` while loading weights and `200` `{"status":"ok"}` once ready.
- `discovery-auth-reject` returns HTTP `401` on `GET /v1/models` and `GET /slots` when the `Authorization: Bearer` header is missing or uses a wrong key.
- `discovery-models-list` returns HTTP `200` on authenticated `GET /v1/models` with `"id": "local-coder-agent"` inside `data`.
- `discovery-slots-idle` returns HTTP `200` on authenticated `GET /slots` showing single slot `id: 0` (`-np 1`) with `is_processing: false` when idle.
- `discovery-surface-hardening` keeps `--no-webui` disabled (no Llama Chat web UI at `/`) and enforces `--cors-origins localhost` against foreign browser `Origin` headers.

## How to get to it (user POV)

- Run `powershell -ExecutionPolicy Bypass -File scripts/windows/smoke-test.ps1 -Port 9931` from repo root (automatically verifies loopback binding, missing/wrong key `401`, and `local-coder-agent` in `/v1/models`).
- Query `GET http://127.0.0.1:9931/health` without authentication from Windows PowerShell 5.1 (`Invoke-RestMethod`) or WSL2 `curl`.
- Query `GET http://127.0.0.1:9931/v1/models` and `GET http://127.0.0.1:9931/slots` with header `Authorization: Bearer <key>` loaded in memory from `/etc/local-ai/api.key`.

## Driving it with local-ai harness

Preconditions:

- `local-ai@agent.service` was started by this verification run via `scripts/windows/start-session.ps1 -Role agent -TimeoutSec 60` and reported healthy.
- Evidence directory `$runDir = ".audit/verify/$runId"` exists (UTC `$runId`, matching `../SKILL.md`).
- Single-GPU isolation holds (no `benchmark.sh` on port `19931` or second `llama-server` running).

- **Verify loopback-only TCP listener.** Inspect active Windows and WSL2 sockets on port `9931`. Run `Get-NetTCPConnection -LocalPort 9931 -State Listen | Select-Object LocalAddress,LocalPort,OwningProcess | Out-File -Encoding utf8 "$runDir/port-9931-win.txt"; wsl.exe -d Ubuntu -u root -- ss -tlnp 'sport = :9931' | Out-File -Encoding utf8 "$runDir/port-9931-wsl.txt"`. Every Windows listener has `LocalAddress` equal to `127.0.0.1` (no `0.0.0.0` or `::`), and WSL2 `ss` shows `127.0.0.1:9931` owned by `llama-server`.
- **Check unauthenticated health.** Call `/health` with no Bearer header. Run `$h = Invoke-WebRequest -UseBasicParsing -Method Get -Uri 'http://127.0.0.1:9931/health'; "HTTP $($h.StatusCode) $($h.Content)" | Tee-Object -FilePath "$runDir/health.txt"`. Status is `HTTP 200` and body contains `"status":"ok"`.
- **Check auth rejection (`401`).** Probe `/v1/models` without a key and with a bogus Bearer token using `System.Net.Http.HttpClient` so `401` does not throw away status details. Run:
  `Add-Type -AssemblyName System.Net.Http; $c = New-Object System.Net.Http.HttpClient; try { $r1 = $c.GetAsync('http://127.0.0.1:9931/v1/models').GetAwaiter().GetResult(); $req2 = New-Object System.Net.Http.HttpRequestMessage ([System.Net.Http.HttpMethod]::Get, 'http://127.0.0.1:9931/v1/models'); $req2.Headers.Authorization = New-Object System.Net.Http.Headers.AuthenticationHeaderValue ('Bearer', ('wrong-' + [guid]::NewGuid().ToString('N'))); $r2 = $c.SendAsync($req2).GetAwaiter().GetResult(); "no_key=$([int]$r1.StatusCode) wrong_key=$([int]$r2.StatusCode)" | Tee-Object -FilePath "$runDir/auth-401.txt" } finally { $c.Dispose() }`. Output reads `no_key=401 wrong_key=401`.
- **Discover model alias and slot 0 state.** Load `/etc/local-ai/api.key` strictly in memory, query `/v1/models` and `/slots`, save only the JSON responses (never the key), and clear variables in `finally`. Run:
  `$raw = & wsl.exe -d Ubuntu -u root -- cat /etc/local-ai/api.key 2>$null; $k = (($raw | Out-String) -replace '\x00', '').Trim(); $hdr = @{ Authorization = "Bearer $k" }; try { (Invoke-RestMethod -Method Get -Uri 'http://127.0.0.1:9931/v1/models' -Headers $hdr | ConvertTo-Json -Depth 6) | Out-File -Encoding utf8 "$runDir/models.json"; (Invoke-RestMethod -Method Get -Uri 'http://127.0.0.1:9931/slots' -Headers $hdr | ConvertTo-Json -Depth 6) | Out-File -Encoding utf8 "$runDir/slots-idle.json" } finally { Remove-Variable raw, k, hdr -ErrorAction SilentlyContinue }`. `models.json` lists `"id": "local-coder-agent"`, and `slots-idle.json` shows one entry with `"id": 0` and `"is_processing": false`.
- **Verify `--no-webui` and CORS boundary.** Probe `/` and a cross-origin request with `Origin: https://evil.example`. Run:
  `Add-Type -AssemblyName System.Net.Http; $c = New-Object System.Net.Http.HttpClient; try { $root = $c.GetAsync('http://127.0.0.1:9931/').GetAwaiter().GetResult(); $corsReq = New-Object System.Net.Http.HttpRequestMessage ([System.Net.Http.HttpMethod]::Get, 'http://127.0.0.1:9931/health'); $corsReq.Headers.Add('Origin', 'https://evil.example'); $corsResp = $c.SendAsync($corsReq).GetAwaiter().GetResult(); $acao = if ($corsResp.Headers.Contains('Access-Control-Allow-Origin')) { ($corsResp.Headers.GetValues('Access-Control-Allow-Origin') -join ',') } else { '<absent>' }; "webui_root_status=$([int]$root.StatusCode) evil_origin_status=$([int]$corsResp.StatusCode) acao=$acao" | Tee-Object -FilePath "$runDir/surface-hardening.txt" } finally { $c.Dispose() }`. Root `/` does not serve the Llama Chat UI (returns `404` or `401` per `--no-webui` + `--api-key-file`), and `acao` is `<absent>` (not `https://evil.example` or `*`).
- **Proof.** Confirm `port-9931-win.txt`, `port-9931-wsl.txt`, `health.txt`, `auth-401.txt`, `models.json`, `slots-idle.json`, and `surface-hardening.txt` exist in `.audit/verify/<run-id>/`, contain zero occurrences of the API key, and survive `stop-session.ps1`.

## Gotchas

- **Use `127.0.0.1`, never `localhost`:** On Windows 10 WSL2 NAT, `wslrelay.exe` listens on IPv4 `127.0.0.1` only. Resolving `localhost` to IPv6 `::1` causes connection refused errors even while the service is healthy.
- **`GET /health` alone is not full readiness proof:** `/health` is unauthenticated and only proves the model loaded. Always verify `/v1/models` (`401` without key, `200` with key listing `local-coder-agent`) and a real completion before declaring the API usable.
- **API key hygiene:** `/etc/local-ai/api.key` is `0640 root:local-ai` (>= 32 printable chars, generated as 64-char hex by `deploy-service.sh`). Never echo `$k`, pass `--api-key` on a CLI command line, or save headers into `.audit/` artifacts.
- **PowerShell 5.1 `Invoke-WebRequest` without `-UseBasicParsing`:** In Windows PowerShell 5.1, omitting `-UseBasicParsing` can fail in headless/non-interactive shells due to IE engine initialization; always pass `-UseBasicParsing` or use `Invoke-RestMethod` / `System.Net.Http.HttpClient`.
- **`GET /slots` requires Bearer auth:** Because `local-ai@.service` runs with `--api-key-file`, `GET /slots` returns `401` unless authenticated, unlike `GET /health`.
