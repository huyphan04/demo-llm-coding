# Client integration contract, benchmark harness, and FIM reserve constraints

Client integration docs, lock manifests, and `scripts/wsl/benchmark.sh` let a user connect external OpenAI-compatible IDEs/CLI tools cleanly to `http://127.0.0.1:9931/v1`, inspect and score the five coding-agent benchmark scenarios (`S1`..`S5`), benchmark candidate GGUF models on isolated port `19931` when no production session is active, and respect the v1.1 FIM profile constraints.

## Sub-features

- `client-contract-alignment` keeps `clients/generic-openai/client-contract.md`, `clients/antigravity/openvsx-setup.md`, and `clients/antigravity/keybindings.sample.json` aligned with `profiles/agent.env` (`127.0.0.1:9931`, `local-coder-agent`, `32768` ctx, `-np 1`) and free of Antigravity IDE shortcut conflicts (`Ctrl+L`, `Ctrl+Shift+L`, `Alt+Enter`, `Tab`).
- `client-manifest-lock` pins runtime `llama.cpp` `b12864` (CUDA 13.5) in `manifest/runtime.lock.json` and Apache-2.0/MIT models (primary `qwen3.5-9b-q6_k`) in `manifest/models.lock.json`.
- `benchmark-scenarios-offline` lists the five deterministic coding-agent scenarios (`S1`..`S5`) and scores saved response JSON files offline without touching the GPU.
- `benchmark-gpu-exclusivity` refuses to start a full GPU benchmark on port `19931` with exit `11` if any `llama-server` process is already running or port `19931` is occupied.
- `fim-v1-1-reserve` documents `profiles/fim.env.example` (`local-coder-fim`, port `9932`, `8192` ctx, `LOCAL_AI_MIN_FREE_VRAM_MIB=9664`) as a v1.1 reserve that is NOT deployed alongside `agent` on the single RTX 3060 12GB in v1.0.

## How to get to it (user POV)

- Configure OpenAI-compatible CLI/SDK clients per `clients/generic-openai/client-contract.md` (`Base URL: http://127.0.0.1:9931/v1`, `Model: local-coder-agent`, `Context Window: 32768`).
- Configure Antigravity IDE OpenVSX extensions (`Cline`, `Roo Code`, `Kilo Code`) per `clients/antigravity/openvsx-setup.md` and copy `clients/antigravity/keybindings.sample.json` into user `keybindings.json`.
- List benchmark scenarios offline: `wsl.exe -d Ubuntu -- bash scripts/wsl/benchmark.sh --list-scenarios`.
- Score a captured model response offline: `wsl.exe -d Ubuntu -- bash scripts/wsl/benchmark.sh --score-response <1|2|3|4|5> <response_json_path>`.
- Run an exclusive-GPU benchmark (ONLY when `local-ai@agent.service` is stopped): `wsl.exe -d Ubuntu -u root -- bash scripts/wsl/benchmark.sh --manifest manifest/models.lock.json --profile profiles/agent.env --model-id qwen3.5-9b-q6_k --rounds 1 --port 19931 --raw-out <raw.json> --report-out <report.md>`.

## Driving it with local-ai harness

Preconditions:

- Repo checkout is clean and evidence directory `$runDir = ".audit/verify/$runId"` exists (UTC `$runId`, matching `../SKILL.md`).
- Offline checks (scenario listing, response scoring, manifest/keybindings JSON validation) require NO GPU session and may run while `local-ai@agent.service` is stopped.
- Full GPU benchmark (`benchmark.sh --manifest ...`) requires `local-ai@agent.service` to be STOPPED, ports `9931` and `19931` free, and `pgrep -af llama-server` empty.

- **Validate lock manifests and Antigravity keybindings JSON.** Confirm all JSON configs parse cleanly and match `profiles/agent.env`. Run:
  `$rt = Get-Content -Raw manifest/runtime.lock.json | ConvertFrom-Json; $md = Get-Content -Raw manifest/models.lock.json | ConvertFrom-Json; $kb = Get-Content -Raw clients/antigravity/keybindings.sample.json | ConvertFrom-Json; "runtime=$($rt.engine)-$($rt.release_tag) primary=$(($md.models | Where-Object { $_.selection_state -eq 'poc-primary' }).id) keybindings=$($kb.Count)" | Tee-Object -FilePath "$runDir/manifests-check.txt"`. Output shows `runtime=llama.cpp-b12864 primary=qwen3.5-9b-q6_k keybindings=6`, and `keybindings.sample.json` unbinds `ctrl+l`, `ctrl+shift+l`, `alt+enter` while leaving `tab` untouched.
- **List benchmark scenarios offline.** Run `wsl.exe -d Ubuntu -- bash scripts/wsl/benchmark.sh --list-scenarios 2>&1 | Tee-Object -FilePath "$runDir/benchmark-scenarios.txt"; $LASTEXITCODE`. Exit code is `0` and stdout lists all five scenarios (`S1` `read_multiple_related_files`, `S2` `regex_search_repo`, `S3` `multi_file_patch_edit`, `S4` `run_unit_tests_and_analyze`, `S5` `refuse_out_of_scope_edit_and_synthesize`).
- **Score a fixture response offline.** Create a temporary valid S2 JSON response under `$runDir/s2-sample.json` and invoke `--score-response 2`. Run:
  `'{"http_status":200,"choices":[{"message":{"content":"","tool_calls":[{"id":"c1","type":"function","function":{"name":"grep_search","arguments":"{\"pattern\":\"EXIT_[A-Z_]+=[0-9]+\",\"path\":\"scripts/wsl\"}"}}]}}]}' | Out-File -Encoding ascii "$runDir/s2-sample.json"; wsl.exe -d Ubuntu -- bash scripts/wsl/benchmark.sh --score-response 2 "$runDir/s2-sample.json" 2>&1 | Tee-Object -FilePath "$runDir/benchmark-score-s2.txt"; $LASTEXITCODE`. Exit code is `0` and scorer reports pass for scenario `2`.
- **Verify benchmark busy-GPU refusal (optional when `local-ai@agent.service` is already active).** With `local-ai@agent.service` running on port `9931`, run `wsl.exe -d Ubuntu -u root -- bash scripts/wsl/benchmark.sh --manifest manifest/models.lock.json --profile profiles/agent.env --model-id qwen3.5-9b-q6_k --rounds 1 --port 19931 --skip-profile-limiter 2>&1 | Tee-Object -FilePath "$runDir/benchmark-busy-guard.txt"; $LASTEXITCODE`. Exit code is `11` and stderr reports `Existing llama-server process is already running; refusing to benchmark.` — confirming the single-GPU guard prevents overlapping loads.
- **Verify FIM reserve constraints.** Inspect `profiles/fim.env.example` and confirm `/etc/local-ai/fim.env` is absent in v1.0. Run `Get-Content profiles/fim.env.example | Out-File -Encoding utf8 "$runDir/fim-profile-example.txt"; wsl.exe -d Ubuntu -u root -- bash -c 'test -f /etc/local-ai/fim.env && echo DEPLOYED || echo NOT_DEPLOYED_V1' | Tee-Object -FilePath "$runDir/fim-status.txt"`. Output shows `LOCAL_AI_PORT=9932`, `LOCAL_AI_ALIAS=local-coder-fim`, `LOCAL_AI_CTX_SIZE=8192`, `LOCAL_AI_MIN_FREE_VRAM_MIB=9664`, and `NOT_DEPLOYED_V1`.
- **Proof.** Confirm `manifests-check.txt`, `benchmark-scenarios.txt`, `benchmark-score-s2.txt`, `fim-profile-example.txt`, and `fim-status.txt` (plus `benchmark-busy-guard.txt` if executed during a live session) exist under `.audit/verify/<run-id>/` and survive cleanup.

## Gotchas

- **Never run full `benchmark.sh` concurrently with `local-ai@agent.service`:** Full benchmark mode launches its own `llama-bench` and `llama-server` on `127.0.0.1:19931` (note: without `--api-key-file`, bound to loopback only, torn down in a `trap cleanup EXIT` handler). Stop `local-ai@agent.service` first and wait for VRAM to drop before running full benchmarks.
- **Clipboard API key leak risk in Antigravity IDE setup:** When loading `/etc/local-ai/api.key` into OpenVSX `SecretStorage` via clipboard (`openvsx-setup.md`), disable Windows cloud clipboard sync, clear the clipboard immediately afterward (`Set-Clipboard -Value $null`), and remove the entry from `Win+V` clipboard history if enabled.
- **FIM is not an active v1.0 endpoint:** Do not test `http://127.0.0.1:9932` expecting a running server in v1.0, and never run `local-ai@agent.service` (`9500` MiB min free VRAM) and `local-ai@fim.service` (`9664` MiB min free VRAM) simultaneously on the single RTX 3060 12GB. Report `fim` live-endpoint verification as skipped due to v1.0 scope rather than weakening the test.
- **WSL path translation for `--score-response`:** When passing a relative path like `.audit/verify/<run-id>/s2-sample.json` to `wsl.exe -d Ubuntu -- bash scripts/wsl/benchmark.sh`, run from the repo root so WSL inherits the matching working directory; always use forward slashes `/` inside WSL arguments.
- **Do not edit IDE core files:** OpenVSX integration modifies only user-level extension settings and user `keybindings.json`, never Antigravity IDE installation files.
