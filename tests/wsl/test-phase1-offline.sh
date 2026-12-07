#!/usr/bin/env bash
set -euo pipefail

# Offline integration test suite for Phase 1 (T-107 / Gate IC-1).
# Exercises manifest schemas, update-wslconfig.ps1, sanitize-wsl.sh, and
# install-runtime.sh using isolated temporary files and mocks only.

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd -- "${SCRIPT_DIR}/../.." && pwd)"

PASS_COUNT=0
FAIL_COUNT=0
LAST_RC=0
LAST_OUT=""
LAST_ERR=""

WSL_TMP_ROOT="$(mktemp -d /tmp/local-ai-ic1.XXXXXX)"
WIN_TMP_ROOT_WSL=""
LAST_OUT_FILE="${WSL_TMP_ROOT}/cmd.out"
LAST_ERR_FILE="${WSL_TMP_ROOT}/cmd.err"

cleanup() {
  if [[ -n "$WIN_TMP_ROOT_WSL" && -d "$WIN_TMP_ROOT_WSL" ]]; then
    rm -rf -- "$WIN_TMP_ROOT_WSL" || true
  fi
  if [[ -n "$WSL_TMP_ROOT" && -d "$WSL_TMP_ROOT" ]]; then
    rm -rf -- "$WSL_TMP_ROOT" || true
  fi
}
trap cleanup EXIT

pass() {
  PASS_COUNT=$((PASS_COUNT + 1))
  printf '[PASS] %s\n' "$1"
}

fail() {
  FAIL_COUNT=$((FAIL_COUNT + 1))
  printf '[FAIL] %s: %s\n' "$1" "$2" >&2
}

run_cmd() {
  set +e
  "$@" >"$LAST_OUT_FILE" 2>"$LAST_ERR_FILE"
  LAST_RC=$?
  set -e
  LAST_OUT="$(tr -d '\r' < "$LAST_OUT_FILE")"
  LAST_ERR="$(tr -d '\r' < "$LAST_ERR_FILE")"
}

assert_rc() {
  local expected="$1"
  local label="$2"
  if [[ "$LAST_RC" -eq "$expected" ]]; then
    pass "$label (exit $expected)"
    return 0
  fi
  fail "$label" "expected exit $expected, got $LAST_RC | stdout=${LAST_OUT} | stderr=${LAST_ERR}"
  return 1
}

assert_contains() {
  local haystack="$1"
  local needle="$2"
  local label="$3"
  if [[ "$haystack" == *"$needle"* ]]; then
    pass "$label"
    return 0
  fi
  fail "$label" "missing substring '$needle'"
  return 1
}

init_win_temp_root() {
  local win_tmp_raw win_tmp_base
  win_tmp_raw="$(powershell.exe -NoProfile -NonInteractive -Command '[System.IO.Path]::GetTempPath()' | tr -d '\r')"
  if [[ -z "$win_tmp_raw" ]]; then
    printf 'FATAL: Failed to resolve Windows temp path via powershell.exe\n' >&2
    exit 1
  fi
  win_tmp_base="$(wslpath -u "$win_tmp_raw")"
  WIN_TMP_ROOT_WSL="$(mktemp -d "${win_tmp_base%/}/local-ai-ic1-win.XXXXXX")"
}

run_static_gate() {
  printf '\n=== Gate 0: Static, Encoding, and Syntax Checks ===\n'

  local rel
  for rel in \
    "manifest/runtime.lock.json" \
    "manifest/models.lock.json" \
    "scripts/windows/update-wslconfig.ps1" \
    "scripts/wsl/sanitize-wsl.sh" \
    "scripts/wsl/install-runtime.sh" \
    "tests/wsl/test-phase1-offline.sh"; do
    if [[ -f "${REPO_ROOT}/${rel}" ]]; then
      pass "Exists: ${rel}"
    else
      fail "Exists: ${rel}" "file not found"
    fi
  done

  run_cmd python3 - "$REPO_ROOT" <<'PY'
import os
import sys
from pathlib import Path

repo_root = Path(sys.argv[1])
targets = []
for dirpath, dirnames, filenames in os.walk(repo_root):
    dirnames[:] = [d for d in dirnames if d not in {".git", ".audit"}]
    for name in filenames:
        if name.endswith(".sh") or name.endswith(".json"):
            targets.append(Path(dirpath) / name)

targets.sort()
if not targets:
    print("No *.sh or *.json files found in repository.", file=sys.stderr)
    sys.exit(1)

expected_rel = {
    "manifest/runtime.lock.json",
    "manifest/models.lock.json",
    "scripts/wsl/sanitize-wsl.sh",
    "scripts/wsl/install-runtime.sh",
    "tests/wsl/test-phase1-offline.sh",
}
found_rel = {p.relative_to(repo_root).as_posix() for p in targets}
missing = sorted(expected_rel - found_rel)
if missing:
    print(f"Missing expected .sh/.json files: {missing}", file=sys.stderr)
    sys.exit(1)

errors = []
for path in targets:
    rel = path.relative_to(repo_root).as_posix()
    raw = path.read_bytes()
    if b"\r" in raw:
        idx = raw.index(b"\r")
        errors.append(f"{rel}: contains CR (0x0D) byte at offset {idx}")
    if raw.startswith(b"\xef\xbb\xbf"):
        errors.append(f"{rel}: contains UTF-8 BOM")
    try:
        raw.decode("utf-8")
    except UnicodeDecodeError as exc:
        errors.append(f"{rel}: invalid UTF-8 ({exc})")

if errors:
    for err in errors:
        print(err, file=sys.stderr)
    sys.exit(1)

print(f"Verified 0 CR bytes, no BOM, valid UTF-8 across {len(targets)} file(s): {', '.join(sorted(found_rel))}")
PY
  if [[ "$LAST_RC" -eq 0 ]]; then
    pass "Zero CR bytes and valid UTF-8 no-BOM across all *.sh and *.json (${LAST_OUT})"
  else
    fail "Zero CR bytes across *.sh and *.json" "$LAST_ERR"
  fi

  local sh_rel
  for sh_rel in \
    "scripts/wsl/sanitize-wsl.sh" \
    "scripts/wsl/install-runtime.sh" \
    "tests/wsl/test-phase1-offline.sh"; do
    run_cmd bash -n "${REPO_ROOT}/${sh_rel}"
    assert_rc 0 "bash -n ${sh_rel}" || true
  done

  local ps1_win ps_ast_cmd
  ps1_win="$(wslpath -w "${REPO_ROOT}/scripts/windows/update-wslconfig.ps1")"
  ps_ast_cmd="\$ErrorActionPreference = 'Stop'; \$errors = \$null; \$tokens = \$null; \$null = [System.Management.Automation.Language.Parser]::ParseFile('${ps1_win//\'/\'\'}', [ref]\$tokens, [ref]\$errors); if (\$errors.Count -ne 0) { \$errors | ForEach-Object { [Console]::Error.WriteLine(\$_.ToString()) }; exit 1 }; Write-Output ('AST_OK tokens=' + \$tokens.Count + ' errors=0')"
  run_cmd powershell.exe -NoProfile -NonInteractive -Command "$ps_ast_cmd"
  assert_rc 0 "PowerShell AST parse scripts/windows/update-wslconfig.ps1 (${LAST_OUT})" || true
}

run_case1_manifests() {
  printf '\n=== Case 1: Manifest Schema Validation ===\n'

  run_cmd python3 - "${REPO_ROOT}/manifest/runtime.lock.json" <<'PY'
import json
import re
import sys
from pathlib import Path

data = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
assert isinstance(data, dict), "runtime.lock.json root must be object"
assert type(data.get("schema_version")) is int and data["schema_version"] == 1, "schema_version must be 1"
assert data.get("release_tag") == "b12864", f"unexpected release_tag: {data.get('release_tag')!r}"
assert data.get("cuda_version") == "13.5", f"unexpected cuda_version: {data.get('cuda_version')!r}"
assert data.get("install_dir") == "/opt/local-ai/releases/b12864", f"unexpected install_dir: {data.get('install_dir')!r}"
assert data.get("current_symlink") == "/opt/local-ai/current", f"unexpected current_symlink: {data.get('current_symlink')!r}"

artifacts = data.get("artifacts")
assert isinstance(artifacts, dict), "artifacts must be object"
expected_prefix = "https://github.com/ggml-org/llama.cpp/releases/download/b12864/"
hex64 = re.compile(r"^[0-9a-f]{64}$")

for key in ("runtime", "cudart"):
    art = artifacts.get(key)
    assert isinstance(art, dict), f"missing artifacts.{key}"
    fn = art.get("filename")
    assert isinstance(fn, str) and fn and "/" not in fn and "\\" not in fn, f"invalid {key}.filename"
    sz = art.get("size_bytes")
    assert type(sz) is int and sz > 0, f"{key}.size_bytes must be positive int, got {sz!r}"
    sha = art.get("sha256")
    assert isinstance(sha, str) and hex64.fullmatch(sha), f"{key}.sha256 must be 64 lowercase hex chars"
    url = art.get("url")
    assert isinstance(url, str) and url.startswith(expected_prefix) and url.endswith("/" + fn), (
        f"{key}.url invalid: {url!r}"
    )

assert artifacts["runtime"]["filename"] != artifacts["cudart"]["filename"], "runtime and cudart filenames must differ"
assert artifacts["runtime"]["sha256"] != artifacts["cudart"]["sha256"], "runtime and cudart sha256 must differ"
print("runtime.lock.json validated (b12864, CUDA 13.5, 2 artifacts)")
PY
  if [[ "$LAST_RC" -eq 0 ]]; then
    pass "manifest/runtime.lock.json schema validation"
  else
    fail "manifest/runtime.lock.json schema validation" "$LAST_ERR"
  fi

  run_cmd python3 - "${REPO_ROOT}/manifest/models.lock.json" <<'PY'
import json
import re
import sys
from pathlib import Path

data = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
assert isinstance(data, dict), "models.lock.json root must be object"
assert type(data.get("schema_version")) is int and data["schema_version"] == 1, "schema_version must be 1"

allowed = data.get("allowed_licenses")
assert isinstance(allowed, list) and all(isinstance(x, str) for x in allowed), "allowed_licenses must be string list"
assert "Apache-2.0" in allowed and "MIT" in allowed, f"allowed_licenses must contain Apache-2.0 and MIT: {allowed!r}"

models = data.get("models")
assert isinstance(models, list) and len(models) >= 4, f"expected at least 4 models, got {len(models) if isinstance(models, list) else type(models)}"

required_keys = {
    "id",
    "role",
    "selection_state",
    "hf_repo",
    "hf_revision",
    "filename",
    "download_path",
    "size_bytes",
    "sha256",
    "license",
    "recommended_ctx",
    "estimated_vram_mib_np1",
}
hex64 = re.compile(r"^[0-9a-f]{64}$")
seen_ids = set()

for idx, m in enumerate(models):
    assert isinstance(m, dict), f"models[{idx}] must be object"
    missing = sorted(required_keys - set(m.keys()))
    assert not missing, f"models[{idx}] missing keys: {missing}"
    mid = m["id"]
    assert isinstance(mid, str) and mid, f"models[{idx}].id invalid"
    assert mid not in seen_ids, f"duplicate model id: {mid}"
    seen_ids.add(mid)
    for sk in ("role", "selection_state", "hf_repo", "hf_revision", "filename", "download_path"):
        assert isinstance(m[sk], str) and m[sk], f"{mid}.{sk} must be non-empty string"
    assert m["license"] in allowed, f"{mid}.license={m['license']!r} not in allowed_licenses={allowed!r}"
    assert isinstance(m["sha256"], str) and hex64.fullmatch(m["sha256"]), f"{mid}.sha256 invalid"
    assert type(m["size_bytes"]) is int and m["size_bytes"] > 0, f"{mid}.size_bytes must be > 0"
    assert type(m["recommended_ctx"]) is int and m["recommended_ctx"] > 0, f"{mid}.recommended_ctx must be > 0"
    assert type(m["estimated_vram_mib_np1"]) is int and m["estimated_vram_mib_np1"] > 0, f"{mid}.estimated_vram_mib_np1 must be > 0"

print(f"models.lock.json validated ({len(seen_ids)} unique models: {', '.join(sorted(seen_ids))})")
PY
  if [[ "$LAST_RC" -eq 0 ]]; then
    pass "manifest/models.lock.json schema validation"
  else
    fail "manifest/models.lock.json schema validation" "$LAST_ERR"
  fi
}

run_case2_wslconfig() {
  printf '\n=== Case 2: scripts/windows/update-wslconfig.ps1 ===\n'

  local ps1_win cfg_wsl cfg_win bad_wsl bad_win
  ps1_win="$(wslpath -w "${REPO_ROOT}/scripts/windows/update-wslconfig.ps1")"
  cfg_wsl="${WIN_TMP_ROOT_WSL}/test.wslconfig"
  cfg_win="$(wslpath -w "$cfg_wsl")"

  run_cmd powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "$ps1_win" -CheckOnly -Apply -ConfigPath "$cfg_win"
  assert_rc 12 "update-wslconfig.ps1 rejects conflicting -CheckOnly -Apply" || true

  python3 - "$cfg_wsl" <<'PY'
import sys
from pathlib import Path

content = "[wsl2]\r\nprocessors=10\r\nguiApplications=false\r\nnetworkingMode=Mirrored\r\nfirewall=false\r\n"
Path(sys.argv[1]).write_bytes(content.encode("utf-8"))
PY

  run_cmd powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "$ps1_win" -CheckOnly -ConfigPath "$cfg_win"
  assert_rc 11 "update-wslconfig.ps1 -CheckOnly on dirty INI exits 11" || true

  run_cmd powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "$ps1_win" -Apply -ConfigPath "$cfg_win"
  assert_rc 0 "update-wslconfig.ps1 -Apply on dirty INI exits 0" || true

  local -a backups
  shopt -s nullglob
  backups=("${cfg_wsl}.bak."*)
  shopt -u nullglob
  if [[ "${#backups[@]}" -eq 1 ]]; then
    pass "update-wslconfig.ps1 -Apply created exactly 1 backup (${backups[0]##*/})"
  else
    fail "update-wslconfig.ps1 backup count" "expected 1 backup, found ${#backups[@]}"
  fi

  if [[ "${#backups[@]}" -ge 1 ]]; then
    run_cmd python3 - "$cfg_wsl" "${backups[0]}" <<'PY'
import re
import sys
from pathlib import Path

cfg_path = Path(sys.argv[1])
bak_path = Path(sys.argv[2])

assert re.search(r"\.wslconfig\.bak\.\d{8}-\d{6}$", bak_path.name), f"unexpected backup filename: {bak_path.name}"
expected_bak = b"[wsl2]\r\nprocessors=10\r\nguiApplications=false\r\nnetworkingMode=Mirrored\r\nfirewall=false\r\n"
assert bak_path.read_bytes() == expected_bak, "backup bytes do not match original dirty INI"

raw = cfg_path.read_bytes()
assert not raw.startswith(b"\xef\xbb\xbf"), "updated .wslconfig must not have UTF-8 BOM"
text = raw.decode("utf-8")

sections = {}
cur = None
for line in text.splitlines():
    s = line.strip()
    if not s or s.startswith("#") or s.startswith(";"):
        continue
    if s.startswith("[") and s.endswith("]"):
        cur = s[1:-1].strip().lower()
        sections.setdefault(cur, {})
        continue
    k, v = s.split("=", 1)
    sections[cur][k.strip()] = v.strip()

for sec_name, kv in sections.items():
    for k in kv:
        assert k.lower() not in ("networkingmode", "firewall"), f"forbidden key {k} remained in [{sec_name}]"

assert sections.get("general", {}).get("instanceIdleTimeout") == "-1", f"missing [general] instanceIdleTimeout=-1: {sections}"
wsl2 = sections.get("wsl2", {})
assert wsl2.get("memory") == "48GB", f"expected [wsl2] memory=48GB: {wsl2}"
assert wsl2.get("processors") == "12", f"expected [wsl2] processors=12: {wsl2}"
assert wsl2.get("swap") == "8GB", f"expected [wsl2] swap=8GB: {wsl2}"
assert wsl2.get("vmIdleTimeout") == "-1", f"missing [wsl2] vmIdleTimeout=-1: {wsl2}"
assert wsl2.get("localhostForwarding") == "true", f"missing [wsl2] localhostForwarding=true: {wsl2}"
assert wsl2.get("guiApplications") == "false", f"unrelated key guiApplications=false not preserved: {wsl2}"
PY
    if [[ "$LAST_RC" -eq 0 ]]; then
      pass "update-wslconfig.ps1 backup integrity, forbidden keys removed, 6 required keys normalized, unrelated key preserved"
    else
      fail "update-wslconfig.ps1 normalized INI verification" "$LAST_ERR"
    fi
  fi

  run_cmd powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "$ps1_win" -CheckOnly -ConfigPath "$cfg_win"
  assert_rc 0 "update-wslconfig.ps1 second -CheckOnly exits 0" || true

  local sha_before sha_after
  sha_before="$(sha256sum -- "$cfg_wsl" | awk '{print $1}')"

  run_cmd powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "$ps1_win" -Apply -ConfigPath "$cfg_win"
  assert_rc 0 "update-wslconfig.ps1 second -Apply exits 0 (idempotent)" || true

  sha_after="$(sha256sum -- "$cfg_wsl" | awk '{print $1}')"
  shopt -s nullglob
  backups=("${cfg_wsl}.bak."*)
  shopt -u nullglob
  if [[ "${#backups[@]}" -eq 1 && "$sha_before" == "$sha_after" ]]; then
    pass "update-wslconfig.ps1 second -Apply did not rewrite file or add backup (backup count = 1)"
  else
    fail "update-wslconfig.ps1 idempotency" "backups=${#backups[@]} sha_before=${sha_before} sha_after=${sha_after}"
  fi

  local missing_wsl missing_win
  missing_wsl="${WIN_TMP_ROOT_WSL}/missing-keys.wslconfig"
  missing_win="$(wslpath -w "$missing_wsl")"
  python3 - "$missing_wsl" <<'PY'
import sys
from pathlib import Path

content = (
    "[general]\r\n"
    "instanceIdleTimeout=-1\r\n"
    "[wsl2]\r\n"
    "vmIdleTimeout=-1\r\n"
    "localhostForwarding=true\r\n"
)
Path(sys.argv[1]).write_bytes(content.encode("utf-8"))
PY

  run_cmd powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "$ps1_win" -CheckOnly -ConfigPath "$missing_win"
  assert_rc 11 "update-wslconfig.ps1 -CheckOnly on INI missing new [wsl2] keys exits 11" || true
  assert_contains "$LAST_OUT" "memory=48GB" "update-wslconfig.ps1 -CheckOnly reports missing memory=48GB" || true
  assert_contains "$LAST_OUT" "processors=12" "update-wslconfig.ps1 -CheckOnly reports missing processors=12" || true
  assert_contains "$LAST_OUT" "swap=8GB" "update-wslconfig.ps1 -CheckOnly reports missing swap=8GB" || true

  run_cmd powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "$ps1_win" -Apply -ConfigPath "$missing_win"
  assert_rc 0 "update-wslconfig.ps1 -Apply on INI missing new [wsl2] keys exits 0" || true

  local -a missing_backups
  shopt -s nullglob
  missing_backups=("${missing_wsl}.bak."*)
  shopt -u nullglob
  if [[ "${#missing_backups[@]}" -eq 1 ]]; then
    pass "update-wslconfig.ps1 missing-key -Apply created exactly 1 backup (${missing_backups[0]##*/})"
  else
    fail "update-wslconfig.ps1 missing-key backup count" "expected 1 backup, found ${#missing_backups[@]}"
  fi

  if [[ "${#missing_backups[@]}" -ge 1 ]]; then
    run_cmd python3 - "$missing_wsl" "${missing_backups[0]}" <<'PY'
import sys
from pathlib import Path

cfg_path = Path(sys.argv[1])
bak_path = Path(sys.argv[2])

expected_bak = (
    b"[general]\r\n"
    b"instanceIdleTimeout=-1\r\n"
    b"[wsl2]\r\n"
    b"vmIdleTimeout=-1\r\n"
    b"localhostForwarding=true\r\n"
)
assert bak_path.read_bytes() == expected_bak, "missing-key backup bytes do not match original INI"

raw = cfg_path.read_bytes()
assert not raw.startswith(b"\xef\xbb\xbf"), "updated .wslconfig must not have UTF-8 BOM"
text = raw.decode("utf-8")

sections = {}
cur = None
for line in text.splitlines():
    s = line.strip()
    if not s or s.startswith("#") or s.startswith(";"):
        continue
    if s.startswith("[") and s.endswith("]"):
        cur = s[1:-1].strip().lower()
        sections.setdefault(cur, {})
        continue
    k, v = s.split("=", 1)
    sections[cur][k.strip()] = v.strip()

assert sections.get("general", {}).get("instanceIdleTimeout") == "-1", f"missing [general] instanceIdleTimeout=-1: {sections}"
wsl2 = sections.get("wsl2", {})
assert wsl2.get("memory") == "48GB", f"missing [wsl2] memory=48GB: {wsl2}"
assert wsl2.get("processors") == "12", f"missing [wsl2] processors=12: {wsl2}"
assert wsl2.get("swap") == "8GB", f"missing [wsl2] swap=8GB: {wsl2}"
assert wsl2.get("vmIdleTimeout") == "-1", f"missing [wsl2] vmIdleTimeout=-1: {wsl2}"
assert wsl2.get("localhostForwarding") == "true", f"missing [wsl2] localhostForwarding=true: {wsl2}"
PY
    if [[ "$LAST_RC" -eq 0 ]]; then
      pass "update-wslconfig.ps1 missing-key -Apply wrote all 6 required keys and preserved exact backup"
    else
      fail "update-wslconfig.ps1 missing-key INI verification" "$LAST_ERR"
    fi
  fi

  run_cmd powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "$ps1_win" -CheckOnly -ConfigPath "$missing_win"
  assert_rc 0 "update-wslconfig.ps1 missing-key -CheckOnly after -Apply exits 0" || true

  local missing_sha_before missing_sha_after
  missing_sha_before="$(sha256sum -- "$missing_wsl" | awk '{print $1}')"

  run_cmd powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "$ps1_win" -Apply -ConfigPath "$missing_win"
  assert_rc 0 "update-wslconfig.ps1 missing-key second -Apply exits 0 (idempotent)" || true

  missing_sha_after="$(sha256sum -- "$missing_wsl" | awk '{print $1}')"
  shopt -s nullglob
  missing_backups=("${missing_wsl}.bak."*)
  shopt -u nullglob
  if [[ "${#missing_backups[@]}" -eq 1 && "$missing_sha_before" == "$missing_sha_after" ]]; then
    pass "update-wslconfig.ps1 missing-key second -Apply did not rewrite file or add backup (backup count = 1)"
  else
    fail "update-wslconfig.ps1 missing-key idempotency" "backups=${#missing_backups[@]} sha_before=${missing_sha_before} sha_after=${missing_sha_after}"
  fi

  bad_wsl="${WIN_TMP_ROOT_WSL}/malformed.wslconfig"
  bad_win="$(wslpath -w "$bad_wsl")"
  python3 - "$bad_wsl" <<'PY'
import sys
from pathlib import Path
Path(sys.argv[1]).write_bytes(b"[wsl2\r\nbroken_line_without_equals\r\n")
PY

  run_cmd powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "$ps1_win" -CheckOnly -ConfigPath "$bad_win"
  assert_rc 12 "update-wslconfig.ps1 malformed INI (-CheckOnly) exits 12" || true

  run_cmd powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "$ps1_win" -Apply -ConfigPath "$bad_win"
  assert_rc 12 "update-wslconfig.ps1 malformed INI (-Apply) exits 12" || true

  run_cmd powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "$ps1_win" -CheckOnly -BogusSwitch -ConfigPath "$cfg_win"
  assert_rc 12 "update-wslconfig.ps1 unknown switch (-BogusSwitch) exits 12" || true

  local inline_wsl inline_win
  inline_wsl="${WIN_TMP_ROOT_WSL}/inline-comment.wslconfig"
  inline_win="$(wslpath -w "$inline_wsl")"
  python3 - "$inline_wsl" <<'PY'
import sys
from pathlib import Path
content = (
    "[general]\r\n"
    "instanceIdleTimeout=-1 # keep instance alive\r\n"
    "[wsl2]\r\n"
    "memory=48GB # 256K context budget\r\n"
    "processors=12 ; match host P-cores\r\n"
    "swap=8GB # paging headroom\r\n"
    "vmIdleTimeout=-1 ; keep vm alive\r\n"
    "localhostForwarding=true # ipv4 relay\r\n"
)
Path(sys.argv[1]).write_bytes(content.encode("utf-8"))
PY
  run_cmd powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "$ps1_win" -CheckOnly -ConfigPath "$inline_win"
  assert_rc 0 "update-wslconfig.ps1 -CheckOnly accepts inline comments on compliant rules" || true

  local ro_wsl ro_win
  ro_wsl="${WIN_TMP_ROOT_WSL}/readonly.wslconfig"
  ro_win="$(wslpath -w "$ro_wsl")"
  python3 - "$ro_wsl" <<'PY'
import sys
from pathlib import Path
Path(sys.argv[1]).write_bytes(b"[wsl2]\r\nfirewall=false\r\n")
PY
  powershell.exe -NoProfile -NonInteractive -Command "Set-ItemProperty -LiteralPath '${ro_win//\'/\'\'}' -Name IsReadOnly -Value \$true"
  run_cmd powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "$ps1_win" -Apply -ConfigPath "$ro_win"
  powershell.exe -NoProfile -NonInteractive -Command "Set-ItemProperty -LiteralPath '${ro_win//\'/\'\'}' -Name IsReadOnly -Value \$false"
  assert_rc 14 "update-wslconfig.ps1 -Apply on read-only target unwraps UnauthorizedAccessException -> exit 14" || true
}

write_mock_systemctl() {
  local mock_path="$1"
  cat >"$mock_path" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

state_dir="${MOCK_SYSTEMCTL_STATE_DIR:?}"
call_log="${MOCK_SYSTEMCTL_CALL_LOG:?}"

cmd="${1:-}"
shift || true

read_state() {
  local unit="$1" field="$2" default_val="$3"
  local f="${state_dir}/${unit}.${field}"
  if [[ -f "$f" ]]; then
    cat -- "$f"
  else
    printf '%s' "$default_val"
  fi
}

write_state() {
  local unit="$1" field="$2" val="$3"
  printf '%s' "$val" > "${state_dir}/${unit}.${field}"
}

case "$cmd" in
  is-active)
    unit="${1:?}"
    val="$(read_state "$unit" active inactive)"
    printf '%s\n' "$val"
    [[ "$val" == "active" ]] && exit 0 || exit 3
    ;;
  is-enabled)
    unit="${1:?}"
    val="$(read_state "$unit" enabled disabled)"
    printf '%s\n' "$val"
    [[ "$val" == "enabled" ]] && exit 0 || exit 1
    ;;
  show)
    has_substate=0
    has_fragment_path=0
    has_value=0
    unit=""
    while [[ $# -gt 0 ]]; do
      case "$1" in
        -p)
          shift
          case "${1:-}" in
            SubState) has_substate=1 ;;
            FragmentPath) has_fragment_path=1 ;;
          esac
          ;;
        --value)
          has_value=1
          ;;
        *)
          unit="$1"
          ;;
      esac
      shift
    done
    if [[ "$has_substate" -eq 1 && "$has_value" -eq 1 ]]; then
      read_state "$unit" sub dead
      printf '\n'
      exit 0
    fi
    if [[ "$has_fragment_path" -eq 1 && "$has_value" -eq 1 ]]; then
      frag_path="$(read_state "$unit" fragment_path "")"
      if [[ -n "$frag_path" ]]; then
        printf '%s\n' "$frag_path"
      fi
      exit 0
    fi
    if [[ "$unit" == "cloudflared.service" && -n "${MOCK_CF_SHOW_OUT:-}" ]]; then
      printf '%s\n' "$MOCK_CF_SHOW_OUT"
    fi
    exit 0
    ;;
  stop)
    unit="${1:?}"
    printf 'stop %s\n' "$unit" >>"$call_log"
    write_state "$unit" active inactive
    write_state "$unit" sub dead
    exit 0
    ;;
  mask)
    unit="${1:?}"
    printf 'mask %s\n' "$unit" >>"$call_log"
    frag_path="$(read_state "$unit" fragment_path "")"
    if [[ "$frag_path" == "/etc/systemd/system/${unit}" ]]; then
      printf "Failed to mask unit: File '%s' already exists\n" "$frag_path" >&2
      exit 1
    fi
    write_state "$unit" enabled masked
    exit 0
    ;;
  disable)
    unit="${1:?}"
    printf 'disable %s\n' "$unit" >>"$call_log"
    write_state "$unit" enabled disabled
    exit 0
    ;;
  *)
    printf 'mock systemctl: unsupported command: %s\n' "$cmd" >&2
    exit 1
    ;;
esac
EOF
  chmod 0755 "$mock_path"
}

write_mock_snap() {
  local mock_path="$1"
  cat >"$mock_path" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

state_dir="${MOCK_SYSTEMCTL_STATE_DIR:?}"
snap_log="${MOCK_SNAP_CALL_LOG:?}"

printf '%s\n' "$*" >>"$snap_log"

if [[ "${1:-}" == "stop" && "${2:-}" == "--disable" && -n "${3:-}" && $# -eq 3 ]]; then
  unit="snap.${3}.service"
  printf 'inactive' > "${state_dir}/${unit}.active"
  printf 'dead' > "${state_dir}/${unit}.sub"
  printf 'disabled' > "${state_dir}/${unit}.enabled"
  exit 0
fi

printf 'mock snap: unsupported command: %s\n' "$*" >&2
exit 1
EOF
  chmod 0755 "$mock_path"
}

seed_unit_state() {
  local state_dir="$1" unit="$2" active="$3" sub="$4" enabled="$5" fragment_path="${6:-}"
  printf '%s' "$active" > "${state_dir}/${unit}.active"
  printf '%s' "$sub" > "${state_dir}/${unit}.sub"
  printf '%s' "$enabled" > "${state_dir}/${unit}.enabled"
  if [[ -n "$fragment_path" ]]; then
    printf '%s' "$fragment_path" > "${state_dir}/${unit}.fragment_path"
  else
    rm -f -- "${state_dir}/${unit}.fragment_path"
  fi
}

run_case3_sanitize_wsl() {
  printf '\n=== Case 3: scripts/wsl/sanitize-wsl.sh ===\n'

  local case3_dir="${WSL_TMP_ROOT}/case3"
  local state_dir="${case3_dir}/state"
  local call_log="${case3_dir}/systemctl.log"
  local mock_systemctl="${case3_dir}/bin/systemctl"
  local cf_dir="${case3_dir}/cloudflared"
  local backup_dir="${case3_dir}/backups"
  local script="${REPO_ROOT}/scripts/wsl/sanitize-wsl.sh"

  mkdir -p "${case3_dir}/bin" "$state_dir" "$cf_dir"
  : >"$call_log"
  write_mock_systemctl "$mock_systemctl"

  export MOCK_SYSTEMCTL_STATE_DIR="$state_dir"
  export MOCK_SYSTEMCTL_CALL_LOG="$call_log"

  run_cmd env LOCAL_AI_SYSTEMCTL_BIN="$mock_systemctl" "$script"
  assert_rc 12 "sanitize-wsl.sh with missing args exits 12" || true

  run_cmd env LOCAL_AI_SYSTEMCTL_BIN="$mock_systemctl" "$script" --bogus
  assert_rc 12 "sanitize-wsl.sh with unknown arg exits 12" || true

  run_cmd env LOCAL_AI_SYSTEMCTL_BIN="$mock_systemctl" "$script" --check --apply
  assert_rc 12 "sanitize-wsl.sh with conflicting --check --apply exits 12" || true

  seed_unit_state "$state_dir" "snap.ollama.listener.service" "inactive" "dead" "masked"
  seed_unit_state "$state_dir" "cloudflared.service" "active" "running" "enabled"
  seed_unit_state "$state_dir" "ssh.socket" "inactive" "dead" "disabled"
  seed_unit_state "$state_dir" "ssh.service" "inactive" "dead" "disabled"
  seed_unit_state "$state_dir" "postgresql@18-main" "active" "running" "enabled"
  seed_unit_state "$state_dir" "redis-server" "active" "running" "enabled"

  run_cmd env LOCAL_AI_SYSTEMCTL_BIN="$mock_systemctl" "$script" --check
  assert_rc 11 "sanitize-wsl.sh --check with active cloudflared.service exits 11" || true
  assert_contains "$LAST_OUT" "cloudflared.service" "sanitize-wsl.sh --check output mentions cloudflared.service" || true

  seed_unit_state "$state_dir" "cloudflared.service" "inactive" "dead" "disabled"

  run_cmd env LOCAL_AI_SYSTEMCTL_BIN="$mock_systemctl" "$script" --check
  assert_rc 0 "sanitize-wsl.sh --check with all 4 forbidden units inactive exits 0" || true

  if [[ "$(id -u)" -ne 0 ]]; then
    run_cmd env LOCAL_AI_SYSTEMCTL_BIN="$mock_systemctl" "$script" --apply
    assert_rc 14 "sanitize-wsl.sh --apply as non-root (default path) exits 14" || true
  else
    run_cmd su -s /bin/bash nobody -c "LOCAL_AI_SYSTEMCTL_BIN='${mock_systemctl}' '${script}' --apply"
    assert_rc 14 "sanitize-wsl.sh --apply as non-root user exits 14" || true
  fi

  seed_unit_state "$state_dir" "snap.ollama.listener.service" "active" "running" "enabled"
  seed_unit_state "$state_dir" "cloudflared.service" "active" "running" "enabled"
  seed_unit_state "$state_dir" "ssh.socket" "inactive" "listening" "enabled"
  seed_unit_state "$state_dir" "ssh.service" "active" "running" "enabled"
  seed_unit_state "$state_dir" "postgresql@18-main" "active" "running" "enabled"
  seed_unit_state "$state_dir" "redis-server" "active" "running" "enabled"

  cat >"${cf_dir}/config.yml" <<'EOF'
tunnel: local-test-tunnel
run_args: --token FAKE_SECRET_TOKEN_999
ingress:
  - hostname: agent.local.test
    service: http://127.0.0.1:9931
  - service: http_status:404
EOF

  : >"$call_log"
  run_cmd env \
    LOCAL_AI_SYSTEMCTL_BIN="$mock_systemctl" \
    LOCAL_AI_BACKUP_DIR="$backup_dir" \
    LOCAL_AI_CLOUDFLARED_CONFIG_DIRS="$cf_dir" \
    LOCAL_AI_ALLOW_NONROOT_TMP=1 \
    "$script" --apply
  assert_rc 0 "sanitize-wsl.sh --apply in /tmp with LOCAL_AI_ALLOW_NONROOT_TMP=1 exits 0" || true
  if [[ "$LAST_OUT" != *"FAKE_SECRET_TOKEN_999"* && "$LAST_ERR" != *"FAKE_SECRET_TOKEN_999"* ]]; then
    pass "sanitize-wsl.sh --apply stdout/stderr did not leak FAKE_SECRET_TOKEN_999"
  else
    fail "sanitize-wsl.sh --apply stdout/stderr secret leak" "FAKE_SECRET_TOKEN_999 appeared in output"
  fi

  local backup_file="${backup_dir}/wsl-services-state.json"
  if [[ -f "$backup_file" ]]; then
    local mode
    mode="$(stat -c '%a' -- "$backup_file")"
    if [[ "$mode" == "600" ]]; then
      pass "sanitize-wsl.sh backup file mode is 600"
    else
      fail "sanitize-wsl.sh backup file mode" "expected 600, got ${mode}"
    fi

    run_cmd python3 - "$backup_file" <<'PY'
import json
import sys
from pathlib import Path

raw = Path(sys.argv[1]).read_text(encoding="utf-8")
assert "FAKE_SECRET_TOKEN_999" not in raw, "secret token leaked into backup file"
data = json.loads(raw)
targets = data["cloudflared"]["ingress_targets"]
assert any(
    t.get("hostname") == "agent.local.test" and t.get("service") == "http://127.0.0.1:9931"
    for t in targets
), f"ingress hostname/service missing from backup: {targets!r}"
PY
    if [[ "$LAST_RC" -eq 0 ]]; then
      pass "sanitize-wsl.sh backup redacted FAKE_SECRET_TOKEN_999 and preserved ingress hostname/service"
    else
      fail "sanitize-wsl.sh backup redaction/ingress check" "$LAST_ERR"
    fi
  else
    fail "sanitize-wsl.sh backup file existence" "missing ${backup_file}"
  fi

  local calls
  calls="$(cat -- "$call_log")"
  assert_contains "$calls" "mask snap.ollama.listener.service" "mock systemctl masked snap.ollama.listener.service" || true
  assert_contains "$calls" "disable cloudflared.service" "mock systemctl disabled cloudflared.service" || true
  assert_contains "$calls" "disable ssh.socket" "mock systemctl disabled ssh.socket" || true
  assert_contains "$calls" "disable ssh.service" "mock systemctl disabled ssh.service" || true

  if grep -Eq 'postgresql@18-main|redis-server' "$call_log"; then
    fail "sanitize-wsl.sh preserved units untouched" "unexpected call touching postgresql@18-main or redis-server: ${calls}"
  else
    pass "sanitize-wsl.sh did not touch postgresql@18-main or redis-server"
  fi

  : >"$call_log"
  run_cmd env \
    LOCAL_AI_SYSTEMCTL_BIN="$mock_systemctl" \
    LOCAL_AI_BACKUP_DIR="$backup_dir" \
    LOCAL_AI_CLOUDFLARED_CONFIG_DIRS="$cf_dir" \
    LOCAL_AI_ALLOW_NONROOT_TMP=1 \
    "$script" --apply
  assert_rc 0 "sanitize-wsl.sh second --apply exits 0 (idempotent)" || true
  if [[ ! -s "$call_log" ]]; then
    pass "sanitize-wsl.sh second --apply issued zero redundant systemctl mutations"
  else
    fail "sanitize-wsl.sh second --apply idempotency" "unexpected systemctl calls: $(cat -- "$call_log")"
  fi

  run_cmd env LOCAL_AI_SYSTEMCTL_BIN="$mock_systemctl" "$script" --check
  assert_rc 0 "sanitize-wsl.sh --check after --apply exits 0" || true

  local snap_case_dir="${case3_dir}/snap-fallback"
  local snap_state_dir="${snap_case_dir}/state"
  local snap_systemctl_log="${snap_case_dir}/systemctl.log"
  local snap_call_log="${snap_case_dir}/snap.log"
  local snap_backup_dir="${snap_case_dir}/backups"
  local mock_snap="${case3_dir}/bin/snap"

  mkdir -p "$snap_state_dir"
  : >"$snap_systemctl_log"
  : >"$snap_call_log"
  write_mock_snap "$mock_snap"

  MOCK_SYSTEMCTL_STATE_DIR="$snap_state_dir"
  MOCK_SYSTEMCTL_CALL_LOG="$snap_systemctl_log"
  export MOCK_SNAP_CALL_LOG="$snap_call_log"

  seed_unit_state "$snap_state_dir" "snap.ollama.listener.service" "active" "running" "enabled" "/etc/systemd/system/snap.ollama.listener.service"
  seed_unit_state "$snap_state_dir" "cloudflared.service" "active" "running" "enabled"
  seed_unit_state "$snap_state_dir" "ssh.socket" "inactive" "listening" "enabled"
  seed_unit_state "$snap_state_dir" "ssh.service" "active" "running" "enabled"
  seed_unit_state "$snap_state_dir" "postgresql@18-main" "active" "running" "enabled"
  seed_unit_state "$snap_state_dir" "redis-server" "active" "running" "enabled"

  run_cmd env \
    LOCAL_AI_SYSTEMCTL_BIN="$mock_systemctl" \
    LOCAL_AI_SNAP_BIN="$mock_snap" \
    LOCAL_AI_BACKUP_DIR="$snap_backup_dir" \
    LOCAL_AI_CLOUDFLARED_CONFIG_DIRS="$cf_dir" \
    LOCAL_AI_ALLOW_NONROOT_TMP=1 \
    "$script" --apply
  assert_rc 0 "sanitize-wsl.sh --apply with snapd /etc/systemd/system unit fallback exits 0" || true

  local snap_calls snap_systemctl_calls
  snap_calls="$(cat -- "$snap_call_log")"
  snap_systemctl_calls="$(cat -- "$snap_systemctl_log")"

  if [[ "$snap_calls" == "stop --disable ollama.listener" ]]; then
    pass "sanitize-wsl.sh snapd fallback invoked snap stop --disable ollama.listener"
  else
    fail "sanitize-wsl.sh snapd fallback snap call" "expected 'stop --disable ollama.listener', got '${snap_calls}'"
  fi

  assert_contains "$snap_systemctl_calls" "mask snap.ollama.listener.service" "snapd fallback attempted systemctl mask snap.ollama.listener.service" || true
  assert_contains "$snap_systemctl_calls" "disable cloudflared.service" "snapd fallback disabled cloudflared.service" || true
  assert_contains "$snap_systemctl_calls" "disable ssh.socket" "snapd fallback disabled ssh.socket" || true
  assert_contains "$snap_systemctl_calls" "disable ssh.service" "snapd fallback disabled ssh.service" || true

  if grep -Eq 'postgresql@18-main|redis-server' "$snap_systemctl_log"; then
    fail "sanitize-wsl.sh snapd fallback preserved units untouched" "unexpected call touching postgresql@18-main or redis-server: ${snap_systemctl_calls}"
  else
    pass "sanitize-wsl.sh snapd fallback did not touch postgresql@18-main or redis-server"
  fi

  if [[ "$(cat -- "${snap_state_dir}/snap.ollama.listener.service.active")" == "inactive" && "$(cat -- "${snap_state_dir}/snap.ollama.listener.service.enabled")" == "disabled" ]]; then
    pass "sanitize-wsl.sh snapd fallback left snap.ollama.listener.service inactive and disabled"
  else
    fail "sanitize-wsl.sh snapd fallback unit state" "active=$(cat -- "${snap_state_dir}/snap.ollama.listener.service.active") enabled=$(cat -- "${snap_state_dir}/snap.ollama.listener.service.enabled")"
  fi

  : >"$snap_systemctl_log"
  : >"$snap_call_log"
  run_cmd env \
    LOCAL_AI_SYSTEMCTL_BIN="$mock_systemctl" \
    LOCAL_AI_SNAP_BIN="$mock_snap" \
    LOCAL_AI_BACKUP_DIR="$snap_backup_dir" \
    LOCAL_AI_CLOUDFLARED_CONFIG_DIRS="$cf_dir" \
    LOCAL_AI_ALLOW_NONROOT_TMP=1 \
    "$script" --apply
  assert_rc 0 "sanitize-wsl.sh second --apply after snapd fallback exits 0 (idempotent)" || true
  if [[ ! -s "$snap_systemctl_log" && ! -s "$snap_call_log" ]]; then
    pass "sanitize-wsl.sh second --apply after snapd fallback issued zero redundant systemctl or snap mutations"
  else
    fail "sanitize-wsl.sh second --apply after snapd fallback idempotency" "systemctl='$(cat -- "$snap_systemctl_log")' snap='$(cat -- "$snap_call_log")'"
  fi

  run_cmd env LOCAL_AI_SYSTEMCTL_BIN="$mock_systemctl" "$script" --check
  assert_rc 0 "sanitize-wsl.sh --check after snapd fallback --apply exits 0" || true

  local broken_systemctl="${case3_dir}/bin/systemctl-broken"
  cat >"$broken_systemctl" <<'EOF'
#!/usr/bin/env bash
printf 'System has not been booted with systemd as init system (PID 1). Can'\''t operate.\n' >&2
exit 1
EOF
  chmod 0755 "$broken_systemctl"
  run_cmd env LOCAL_AI_SYSTEMCTL_BIN="$broken_systemctl" "$script" --check
  assert_rc 14 "sanitize-wsl.sh --check fails closed (exit 14) when systemctl errors" || true

  local redact_dir="${case3_dir}/redact-edge"
  local redact_cf="${redact_dir}/cf"
  local redact_bak="${redact_dir}/backups"
  mkdir -p "$redact_cf"
  seed_unit_state "$snap_state_dir" "cloudflared.service" "active" "running" "enabled"
  cat >"${redact_cf}/config.yml" <<'EOF'
tunnel: edge-tunnel
password: cloudflared
api_secret: "sec\"with\\quotes"
ingress:
  - hostname: app.local.test
    service: "http://127.0.0.1:11434?token=QUERY_SECRET_777&mode=fast"
  - service: http_status:404
EOF
  run_cmd env \
    LOCAL_AI_SYSTEMCTL_BIN="$mock_systemctl" \
    LOCAL_AI_SNAP_BIN="$mock_snap" \
    LOCAL_AI_BACKUP_DIR="$redact_bak" \
    LOCAL_AI_CLOUDFLARED_CONFIG_DIRS="$redact_cf" \
    LOCAL_AI_ALLOW_NONROOT_TMP=1 \
    "$script" --apply
  assert_rc 0 "sanitize-wsl.sh --apply on tricky cloudflared secrets exits 0" || true

  run_cmd python3 - "${redact_bak}/wsl-services-state.json" <<'PY'
import json
import sys
from pathlib import Path

raw = Path(sys.argv[1]).read_text(encoding="utf-8")
assert "QUERY_SECRET_777" not in raw, f"URL query token leaked: {raw}"
assert 'sec\\"with\\\\quotes' not in raw and 'sec"with\\quotes' not in raw, f"quoted secret leaked: {raw}"
data = json.loads(raw)
assert "cloudflared" in data and isinstance(data["cloudflared"], dict), f"top-level 'cloudflared' key corrupted: {list(data.keys())}"
assert "cloudflared.service" in data.get("units", {}), f"unit key corrupted: {list(data.get('units', {}).keys())}"
PY
  if [[ "$LAST_RC" -eq 0 ]]; then
    pass "sanitize-wsl.sh redacted query/escaped secrets without corrupting JSON keys"
  else
    fail "sanitize-wsl.sh tricky secret redaction" "$LAST_ERR"
  fi

  local snap_static_dir="${case3_dir}/snap-static"
  local snap_static_state="${snap_static_dir}/state"
  local snap_static_log="${snap_static_dir}/systemctl.log"
  local snap_static_snap_log="${snap_static_dir}/snap.log"
  local snap_static_bak="${snap_static_dir}/backups"
  local mock_systemctl_strict="${case3_dir}/bin/systemctl-strict"
  local mock_snap_static="${case3_dir}/bin/snap-static"
  mkdir -p "$snap_static_state"
  : >"$snap_static_log"
  : >"$snap_static_snap_log"

  cat >"$mock_snap_static" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >> "${MOCK_SNAP_CALL_LOG:?}"
if [[ "${1:-}" == "stop" && "${2:-}" == "--disable" && -n "${3:-}" ]]; then
  unit="snap.${3}.service"
  printf 'inactive' > "${MOCK_SYSTEMCTL_STATE_DIR}/${unit}.active"
  printf 'dead' > "${MOCK_SYSTEMCTL_STATE_DIR}/${unit}.sub"
  printf 'enabled' > "${MOCK_SYSTEMCTL_STATE_DIR}/${unit}.enabled"
  exit 0
fi
exit 1
EOF
  cp -- "$mock_systemctl" "$mock_systemctl_strict"
  python3 - "$mock_systemctl_strict" <<'PY'
import sys
from pathlib import Path
p = Path(sys.argv[1])
t = p.read_text(encoding="utf-8")
old = '  disable)\n    unit="${1:?}"\n    printf \'disable %s\\n\' "$unit" >>"$call_log"\n    write_state "$unit" enabled disabled\n    exit 0\n    ;;'
new = '''  disable)
    unit="${1:?}"
    printf 'disable %s\\n' "$unit" >>"$call_log"
    if [[ "$unit" == "snap.ollama.listener.service" ]]; then
      printf 'Failed to disable unit: Unit snap.ollama.listener.service is snap-managed\\n' >&2
      exit 1
    fi
    write_state "$unit" enabled disabled
    exit 0
    ;;'''
assert old in t, "disable block not found"
p.write_text(t.replace(old, new, 1), encoding="utf-8")
PY
  chmod 0755 "$mock_snap_static" "$mock_systemctl_strict"

  MOCK_SYSTEMCTL_STATE_DIR="$snap_static_state"
  MOCK_SYSTEMCTL_CALL_LOG="$snap_static_log"
  MOCK_SNAP_CALL_LOG="$snap_static_snap_log"
  seed_unit_state "$snap_static_state" "snap.ollama.listener.service" "active" "running" "enabled" "/etc/systemd/system/snap.ollama.listener.service"
  seed_unit_state "$snap_static_state" "cloudflared.service" "inactive" "dead" "disabled"
  seed_unit_state "$snap_static_state" "ssh.socket" "inactive" "dead" "disabled"
  seed_unit_state "$snap_static_state" "ssh.service" "inactive" "dead" "disabled"
  seed_unit_state "$snap_static_state" "postgresql@18-main" "active" "running" "enabled"
  seed_unit_state "$snap_static_state" "redis-server" "active" "running" "enabled"

  run_cmd env \
    LOCAL_AI_SYSTEMCTL_BIN="$mock_systemctl_strict" \
    LOCAL_AI_SNAP_BIN="$mock_snap_static" \
    LOCAL_AI_BACKUP_DIR="$snap_static_bak" \
    LOCAL_AI_CLOUDFLARED_CONFIG_DIRS="$cf_dir" \
    LOCAL_AI_ALLOW_NONROOT_TMP=1 \
    "$script" --apply
  assert_rc 0 "sanitize-wsl.sh --apply tolerates systemctl disable error after snap stop --disable succeeds" || true

  seed_unit_state "$snap_static_state" "snap.ollama.listener.service" "inactive" "dead" "static" "/etc/systemd/system/snap.ollama.listener.service"
  : >"$snap_static_log"
  : >"$snap_static_snap_log"
  run_cmd env \
    LOCAL_AI_SYSTEMCTL_BIN="$mock_systemctl_strict" \
    LOCAL_AI_SNAP_BIN="$mock_snap_static" \
    LOCAL_AI_BACKUP_DIR="$snap_static_bak" \
    LOCAL_AI_CLOUDFLARED_CONFIG_DIRS="$cf_dir" \
    LOCAL_AI_ALLOW_NONROOT_TMP=1 \
    "$script" --apply
  assert_rc 0 "sanitize-wsl.sh second --apply on static /etc/systemd/system snap unit exits 0" || true
  if [[ ! -s "$snap_static_log" && ! -s "$snap_static_snap_log" ]]; then
    pass "sanitize-wsl.sh static snap unit skipped redundant mask and snap stop calls"
  else
    fail "sanitize-wsl.sh static snap unit idempotency" "systemctl='$(cat -- "$snap_static_log")' snap='$(cat -- "$snap_static_snap_log")'"
  fi

  unset MOCK_SYSTEMCTL_STATE_DIR MOCK_SYSTEMCTL_CALL_LOG MOCK_SNAP_CALL_LOG
}

build_mock_runtime_tarballs() {
  local work_dir="$1"
  local rt_tar="$2"
  local cu_tar="$3"

  local rt_src="${work_dir}/src-rt"
  local cu_src="${work_dir}/src-cu"
  mkdir -p "${rt_src}/build/bin" "${cu_src}/lib"

  local b
  for b in llama-server llama-bench llama-cli; do
    cat >"${rt_src}/build/bin/${b}" <<EOF
#!/usr/bin/env bash
printf 'mock %s\n' "${b}"
EOF
    chmod 0755 "${rt_src}/build/bin/${b}"
  done

  printf 'mock libllama\n' > "${rt_src}/build/bin/libllama.so.0"
  ln -s "libllama.so.0" "${rt_src}/build/bin/libllama.so"

  printf 'mock libcudart\n' > "${cu_src}/lib/libcudart.so.13.5.0"
  ln -s "libcudart.so.13.5.0" "${cu_src}/lib/libcudart.so.13"
  ln -s "libcudart.so.13" "${cu_src}/lib/libcudart.so"

  tar -czf "$rt_tar" -C "$rt_src" .
  tar -czf "$cu_tar" -C "$cu_src" .
}

write_mock_runtime_manifest() {
  local out_path="$1"
  local release_tag="$2"
  local install_dir="$3"
  local current_symlink="$4"
  local rt_tar="$5"
  local cu_tar="$6"
  local corrupt_rt_sha="${7:-0}"
  local use_crlf="${8:-0}"

  python3 - "$out_path" "$release_tag" "$install_dir" "$current_symlink" "$rt_tar" "$cu_tar" "$corrupt_rt_sha" "$use_crlf" <<'PY'
import hashlib
import json
import sys
from pathlib import Path

out_path, tag, install_dir, cur_link, rt_tar, cu_tar, corrupt_flag, crlf_flag = sys.argv[1:]

def meta(p):
    raw = Path(p).read_bytes()
    return len(raw), hashlib.sha256(raw).hexdigest(), Path(p).name, Path(p).resolve().as_uri()

rt_size, rt_sha, rt_name, rt_url = meta(rt_tar)
cu_size, cu_sha, cu_name, cu_url = meta(cu_tar)

if corrupt_flag == "1":
    rt_sha = ("0" if rt_sha[0] != "0" else "1") + rt_sha[1:]

doc = {
    "schema_version": 1,
    "engine": "llama.cpp",
    "release_tag": tag,
    "cuda_version": "13.5",
    "artifacts": {
        "runtime": {
            "filename": rt_name,
            "size_bytes": rt_size,
            "sha256": rt_sha,
            "url": rt_url,
        },
        "cudart": {
            "filename": cu_name,
            "size_bytes": cu_size,
            "sha256": cu_sha,
            "url": cu_url,
        },
    },
    "install_dir": install_dir,
    "current_symlink": cur_link,
}

text = json.dumps(doc, indent=2) + "\n"
if crlf_flag == "1":
    text = text.replace("\n", "\r\n")
Path(out_path).write_bytes(text.encode("utf-8"))
PY
}

run_case4_install_runtime() {
  printf '\n=== Case 4: scripts/wsl/install-runtime.sh ===\n'

  local case4_dir="${WSL_TMP_ROOT}/case4"
  local script="${REPO_ROOT}/scripts/wsl/install-runtime.sh"
  local rt_tar="${case4_dir}/dist/mock-llama-b12864-runtime.tar.gz"
  local cu_tar="${case4_dir}/dist/mock-cudart-b12864.tar.gz"
  local ldd_ok="${case4_dir}/bin/mock-ldd-ok"
  local ldd_fail="${case4_dir}/bin/mock-ldd-fail"

  mkdir -p "${case4_dir}/dist" "${case4_dir}/bin"
  build_mock_runtime_tarballs "$case4_dir" "$rt_tar" "$cu_tar"

  cat >"$ldd_ok" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
target="${1:?}"
[[ -x "$target" ]]
case ":${LD_LIBRARY_PATH:-}:" in
  *":/usr/lib/wsl/lib:"*) ;;
  *) printf 'ERROR: missing /usr/lib/wsl/lib in LD_LIBRARY_PATH\n' >&2; exit 1 ;;
esac
printf '\tlibllama.so.0 => /tmp/mock/libllama.so.0 (0x00007f0000001000)\n'
printf '\tlibcudart.so.13 => /tmp/mock/libcudart.so.13 (0x00007f0000002000)\n'
EOF

  cat >"$ldd_fail" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '\tlibllama.so.0 => /tmp/mock/libllama.so.0 (0x00007f0000001000)\n'
printf '\tlibmissing_cuda.so.13 => not found\n'
EOF
  chmod 0755 "$ldd_ok" "$ldd_fail"

  run_cmd "$script" --manifest "${case4_dir}/missing-manifest.json"
  assert_rc 14 "install-runtime.sh missing manifest exits 14" || true

  local manifest_crlf="${case4_dir}/manifest-crlf.json"
  write_mock_runtime_manifest "$manifest_crlf" "b12864" "${case4_dir}/opt-crlf/releases/b12864" "${case4_dir}/opt-crlf/current" "$rt_tar" "$cu_tar" 0 1
  run_cmd env LOCAL_AI_ALLOW_FILE_URL=1 LOCAL_AI_ALLOW_NONROOT_TMP=1 "$script" --manifest "$manifest_crlf"
  assert_rc 12 "install-runtime.sh manifest with CR exits 12" || true

  if [[ "$(id -u)" -ne 0 ]]; then
    run_cmd "$script" --manifest "${REPO_ROOT}/manifest/runtime.lock.json"
    assert_rc 14 "install-runtime.sh non-root on real manifest/runtime.lock.json exits 14" || true
  else
    run_cmd su -s /bin/bash nobody -c "'${script}' --manifest '${REPO_ROOT}/manifest/runtime.lock.json'"
    assert_rc 14 "install-runtime.sh non-root user on real manifest/runtime.lock.json exits 14" || true
  fi

  local manifest_valid="${case4_dir}/manifest-valid.json"
  local install_dir="${case4_dir}/opt/releases/b12864"
  local current_link="${case4_dir}/opt/current"
  write_mock_runtime_manifest "$manifest_valid" "b12864" "$install_dir" "$current_link" "$rt_tar" "$cu_tar" 0 0

  run_cmd env LOCAL_AI_ALLOW_FILE_URL=1 LOCAL_AI_ALLOW_NONROOT_TMP=1 LOCAL_AI_MIN_FREE_MIB=999999999 "$script" --manifest "$manifest_valid"
  assert_rc 10 "install-runtime.sh insufficient disk space exits 10" || true

  local manifest_badsha="${case4_dir}/manifest-badsha.json"
  local badsha_install="${case4_dir}/opt-badsha/releases/b12864-badsha"
  local badsha_link="${case4_dir}/opt-badsha/current"
  write_mock_runtime_manifest "$manifest_badsha" "b12864-badsha" "$badsha_install" "$badsha_link" "$rt_tar" "$cu_tar" 1 0

  run_cmd env LOCAL_AI_ALLOW_FILE_URL=1 LOCAL_AI_ALLOW_NONROOT_TMP=1 LOCAL_AI_MIN_FREE_MIB=1 "$script" --manifest "$manifest_badsha"
  assert_rc 12 "install-runtime.sh corrupt sha256 mock .tar.gz exits 12" || true
  if [[ ! -e "${case4_dir}/opt-badsha/releases/.tmp-b12864-badsha" ]]; then
    pass "install-runtime.sh deleted .tmp-b12864-badsha after sha256 mismatch"
  else
    fail "install-runtime.sh .tmp cleanup on sha256 mismatch" ".tmp-b12864-badsha still exists"
  fi

  local lddfail_root="${case4_dir}/opt-lddfail"
  local lddfail_prev="${lddfail_root}/releases/prev"
  local lddfail_install="${lddfail_root}/releases/b12864"
  local lddfail_link="${lddfail_root}/current"
  local manifest_lddfail="${case4_dir}/manifest-lddfail.json"
  mkdir -p "$lddfail_prev"
  ln -sfn -- "$lddfail_prev" "$lddfail_link"
  write_mock_runtime_manifest "$manifest_lddfail" "b12864" "$lddfail_install" "$lddfail_link" "$rt_tar" "$cu_tar" 0 0

  run_cmd env \
    LOCAL_AI_ALLOW_FILE_URL=1 \
    LOCAL_AI_ALLOW_NONROOT_TMP=1 \
    LOCAL_AI_MIN_FREE_MIB=1 \
    LOCAL_AI_LDD_BIN="$ldd_fail" \
    "$script" --manifest "$manifest_lddfail"
  assert_rc 12 "install-runtime.sh mock ldd 'not found' exits 12" || true

  if [[ "$(readlink -f -- "$lddfail_link")" == "$(readlink -f -- "$lddfail_prev")" && ! -e "$lddfail_install" ]]; then
    pass "install-runtime.sh left current symlink untouched when ldd failed"
  else
    fail "install-runtime.sh symlink untouched on ldd failure" "current=$(readlink -f -- "$lddfail_link")"
  fi

  run_cmd env \
    LOCAL_AI_ALLOW_FILE_URL=1 \
    LOCAL_AI_ALLOW_NONROOT_TMP=1 \
    LOCAL_AI_MIN_FREE_MIB=1 \
    LOCAL_AI_LDD_BIN="$ldd_ok" \
    "$script" --manifest "$manifest_valid"
  assert_rc 0 "install-runtime.sh valid mock .tar.gz + clean mock ldd exits 0" || true

  if [[ -L "$current_link" && "$(readlink -f -- "$current_link")" == "$(readlink -f -- "$install_dir")" ]]; then
    pass "install-runtime.sh current symlink resolves to install_dir"
  else
    fail "install-runtime.sh current symlink" "link=$(readlink -f -- "$current_link" 2>/dev/null || echo missing)"
  fi

  if [[ -f "${install_dir}/.verified.sha256" && -x "${install_dir}/llama-server" && -x "${install_dir}/llama-bench" && -x "${install_dir}/llama-cli" ]]; then
    pass "install-runtime.sh created .verified.sha256 and executable binaries"
  else
    fail "install-runtime.sh artifacts" "missing .verified.sha256 or binaries in ${install_dir}"
  fi

  if [[ -L "${install_dir}/libcudart.so.13" && "$(readlink -- "${install_dir}/libcudart.so.13")" == "libcudart.so.13.5.0" ]] &&
     [[ -L "${install_dir}/libcudart.so" && "$(readlink -- "${install_dir}/libcudart.so")" == "libcudart.so.13" ]] &&
     [[ -L "${install_dir}/libllama.so" && "$(readlink -- "${install_dir}/libllama.so")" == "libllama.so.0" ]]; then
    pass "install-runtime.sh preserved .so symlinks"
  else
    fail "install-runtime.sh .so symlink preservation" "symlinks missing or dereferenced in ${install_dir}"
  fi

  if [[ ! -e "${case4_dir}/opt/releases/.tmp-b12864" && ! -e "${case4_dir}/opt/releases/.staging-b12864" && ! -e "${case4_dir}/opt/releases/.assemble-b12864" ]]; then
    pass "install-runtime.sh cleaned up temporary directories after install"
  else
    fail "install-runtime.sh temporary directory cleanup" "staging/tmp dirs still present"
  fi

  local marker_inode_before marker_inode_after
  marker_inode_before="$(stat -c '%i' -- "${install_dir}/.verified.sha256")"

  run_cmd env \
    LOCAL_AI_ALLOW_FILE_URL=1 \
    LOCAL_AI_ALLOW_NONROOT_TMP=1 \
    LOCAL_AI_MIN_FREE_MIB=1 \
    LOCAL_AI_LDD_BIN="$ldd_fail" \
    "$script" --manifest "$manifest_valid"
  assert_rc 0 "install-runtime.sh second run exits 0 immediately (idempotent)" || true
  assert_contains "$LAST_OUT" "OK: runtime b12864 already verified" "install-runtime.sh second run reports already verified" || true

  marker_inode_after="$(stat -c '%i' -- "${install_dir}/.verified.sha256")"
  if [[ "$marker_inode_before" == "$marker_inode_after" ]]; then
    pass "install-runtime.sh second run preserved existing .verified.sha256 without reinstalling"
  else
    fail "install-runtime.sh second run inode check" "inode changed ${marker_inode_before} -> ${marker_inode_after}"
  fi

  local manifest_bom="${case4_dir}/manifest-bom.json"
  python3 - "$manifest_valid" "$manifest_bom" <<'PY'
import sys
from pathlib import Path
Path(sys.argv[2]).write_bytes(b"\xef\xbb\xbf" + Path(sys.argv[1]).read_bytes())
PY
  run_cmd env LOCAL_AI_ALLOW_FILE_URL=1 LOCAL_AI_ALLOW_NONROOT_TMP=1 "$script" --manifest "$manifest_bom"
  assert_rc 12 "install-runtime.sh rejects manifest with UTF-8 BOM (exit 12)" || true

  local outside_tmp="/var/tmp/local-ai-escape-$$"
  local escape_link="${case4_dir}/escape-out"
  ln -s -- "$outside_tmp" "$escape_link"
  local manifest_escape="${case4_dir}/manifest-escape.json"
  write_mock_runtime_manifest "$manifest_escape" "b12864" "${escape_link}/releases/b12864" "${escape_link}/current" "$rt_tar" "$cu_tar" 0 0
  if [[ "$(id -u)" -ne 0 ]]; then
    run_cmd env LOCAL_AI_ALLOW_FILE_URL=1 LOCAL_AI_ALLOW_NONROOT_TMP=1 "$script" --manifest "$manifest_escape"
    assert_rc 14 "install-runtime.sh rejects /tmp symlink escape outside /tmp (exit 14)" || true
  else
    chmod 0755 "$WSL_TMP_ROOT" "$case4_dir" "${case4_dir}/dist"
    chmod 0644 "$manifest_escape" "$rt_tar" "$cu_tar"
    run_cmd su -s /bin/bash nobody -c "LOCAL_AI_ALLOW_FILE_URL=1 LOCAL_AI_ALLOW_NONROOT_TMP=1 '${script}' --manifest '${manifest_escape}'"
    assert_rc 14 "install-runtime.sh rejects /tmp symlink escape outside /tmp as non-root (exit 14)" || true
  fi
  rm -f -- "$escape_link"

  local dirlink_root="${case4_dir}/opt-dirlink"
  local dirlink_install="${dirlink_root}/releases/b12864"
  local dirlink_cur="${dirlink_root}/current"
  local manifest_dirlink="${case4_dir}/manifest-dirlink.json"
  mkdir -p "$dirlink_cur"
  write_mock_runtime_manifest "$manifest_dirlink" "b12864" "$dirlink_install" "$dirlink_cur" "$rt_tar" "$cu_tar" 0 0
  run_cmd env \
    LOCAL_AI_ALLOW_FILE_URL=1 \
    LOCAL_AI_ALLOW_NONROOT_TMP=1 \
    LOCAL_AI_MIN_FREE_MIB=1 \
    LOCAL_AI_LDD_BIN="$ldd_ok" \
    "$script" --manifest "$manifest_dirlink"
  assert_rc 12 "install-runtime.sh refuses non-symlink directory at current_symlink (exit 12)" || true
  if [[ ! -e "${dirlink_cur}/b12864" ]]; then
    pass "install-runtime.sh did not create nested symlink inside directory current_symlink"
  else
    fail "install-runtime.sh nested symlink bug" "created ${dirlink_cur}/b12864"
  fi

  local prestaged_root="${case4_dir}/opt-prestaged"
  local prestaged_install="${prestaged_root}/releases/b12864-pre"
  local prestaged_cur="${prestaged_root}/current"
  local prestaged_tmp="${prestaged_root}/releases/.tmp-b12864-pre"
  local manifest_prestaged="${case4_dir}/manifest-prestaged.json"
  mkdir -p "$prestaged_tmp"
  python3 - "$rt_tar" "${prestaged_tmp}/$(basename -- "$rt_tar")" <<'PY'
import sys
from pathlib import Path
raw = bytearray(Path(sys.argv[1]).read_bytes())
raw[0] ^= 0xFF
Path(sys.argv[2]).write_bytes(bytes(raw))
PY
  write_mock_runtime_manifest "$manifest_prestaged" "b12864-pre" "$prestaged_install" "$prestaged_cur" "$rt_tar" "$cu_tar" 0 0
  run_cmd env \
    LOCAL_AI_ALLOW_FILE_URL=1 \
    LOCAL_AI_ALLOW_NONROOT_TMP=1 \
    LOCAL_AI_MIN_FREE_MIB=1 \
    LOCAL_AI_LDD_BIN="$ldd_ok" \
    "$script" --manifest "$manifest_prestaged"
  assert_rc 12 "install-runtime.sh pre-staged same-size corrupt archive fails immediately (exit 12)" || true
  if [[ ! -e "$prestaged_tmp" ]]; then
    pass "install-runtime.sh cleaned up .tmp-b12864-pre on pre-staged corrupt archive"
  else
    fail "install-runtime.sh pre-staged .tmp cleanup" "${prestaged_tmp} still exists"
  fi
}

main() {
  init_win_temp_root
  run_static_gate
  run_case1_manifests
  run_case2_wslconfig
  run_case3_sanitize_wsl
  run_case4_install_runtime

  printf '\n=== Summary (IC-1 Phase 1 Offline Suite) ===\n'
  printf 'Passed: %d\nFailed: %d\n' "$PASS_COUNT" "$FAIL_COUNT"
  if [[ "$FAIL_COUNT" -ne 0 ]]; then
    exit 1
  fi
  exit 0
}

main "$@"
