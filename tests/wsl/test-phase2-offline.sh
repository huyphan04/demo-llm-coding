#!/usr/bin/env bash
set -euo pipefail

# Offline integration test suite for Phase 2 (T-204 / Gate IC-2).
# Exercises static/encoding checks, profile schema validation (RFC 5.3 & 3.4),
# fetch-model.sh offline boundary tests, and benchmark.sh scorer + trap cleanup.

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd -- "${SCRIPT_DIR}/../.." && pwd)"

PASS_COUNT=0
FAIL_COUNT=0
LAST_RC=0
LAST_OUT=""
LAST_ERR=""

WSL_TMP_ROOT="$(mktemp -d /tmp/local-ai-ic2.XXXXXX)"
LAST_OUT_FILE="${WSL_TMP_ROOT}/cmd.out"
LAST_ERR_FILE="${WSL_TMP_ROOT}/cmd.err"
MOCK_SERVER_PID_FILE="${WSL_TMP_ROOT}/mock-llama-server.pid"

cleanup() {
	if [[ -f "$MOCK_SERVER_PID_FILE" ]]; then
		local leftover_pid
		leftover_pid="$(cat -- "$MOCK_SERVER_PID_FILE" 2>/dev/null || true)"
		if [[ -n "$leftover_pid" ]] && kill -0 "$leftover_pid" 2>/dev/null; then
			kill -KILL "$leftover_pid" 2>/dev/null || true
		fi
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

assert_no_model_artifacts() {
	local dir="$1"
	local label="$2"
	if [[ ! -d "$dir" ]]; then
		pass "$label (models dir not created)"
		return 0
	fi
	local -a leftovers=()
	mapfile -t leftovers < <(find "$dir" -maxdepth 1 \( -name '*.part' -o -name '*.gguf' \) -print)
	if [[ "${#leftovers[@]}" -eq 0 ]]; then
		pass "$label"
		return 0
	fi
	fail "$label" "unexpected .part or .gguf artifacts left in ${dir}: ${leftovers[*]}"
	return 1
}

run_group1_static_encoding() {
	printf '\n=== Group 1: Static, Encoding, and Syntax Checks ===\n'

	local -a target_files=(
		"manifest/models.lock.json"
		"scripts/wsl/fetch-model.sh"
		"scripts/wsl/benchmark.sh"
		"profiles/agent.env"
		"profiles/fim.env.example"
		"tests/wsl/test-phase2-offline.sh"
	)

	local rel
	for rel in "${target_files[@]}"; do
		if [[ -f "${REPO_ROOT}/${rel}" ]]; then
			pass "Exists: ${rel}"
		else
			fail "Exists: ${rel}" "file not found"
		fi
	done

	run_cmd python3 - "$REPO_ROOT" "${target_files[@]}" <<'PY'
import json
import sys
from pathlib import Path

repo_root = Path(sys.argv[1])
rels = sys.argv[2:]
errors = []

for rel in rels:
    p = repo_root / rel
    if not p.is_file():
        errors.append(f"{rel}: missing file")
        continue
    raw = p.read_bytes()
    if b"\r" in raw:
        idx = raw.index(b"\r")
        errors.append(f"{rel}: contains CR (0x0D) byte at offset {idx}")
    if raw.startswith(b"\xef\xbb\xbf"):
        errors.append(f"{rel}: contains UTF-8 BOM")
    try:
        text = raw.decode("utf-8")
    except UnicodeDecodeError as exc:
        errors.append(f"{rel}: invalid UTF-8 ({exc})")
        continue
    if rel.endswith(".json"):
        try:
            json.loads(text)
        except json.JSONDecodeError as exc:
            errors.append(f"{rel}: invalid JSON ({exc})")

if errors:
    for err in errors:
        print(err, file=sys.stderr)
    sys.exit(1)

print(f"Verified 0 CR bytes, no UTF-8 BOM, valid UTF-8 across {len(rels)} files")
PY
	if [[ "$LAST_RC" -eq 0 ]]; then
		pass "Zero CR bytes and UTF-8 no-BOM across all 6 Phase 2 files (${LAST_OUT})"
	else
		fail "Encoding & CR check across 6 Phase 2 files" "$LAST_ERR"
	fi

	local sh_rel
	for sh_rel in \
		"scripts/wsl/fetch-model.sh" \
		"scripts/wsl/benchmark.sh" \
		"tests/wsl/test-phase2-offline.sh"; do
		run_cmd bash -n "${REPO_ROOT}/${sh_rel}"
		assert_rc 0 "bash -n ${sh_rel}" || true
	done

	run_cmd python3 - "${REPO_ROOT}/manifest/models.lock.json" <<'PY'
import json
import sys
from pathlib import Path

doc = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
models = doc.get("models") or []
errors = []

ids = [m.get("id") for m in models]
if len(models) != 5 or len(set(ids)) != 5:
    errors.append(f"models: expected 5 unique models, got {len(models)} ({len(set(ids))} unique): {ids}")

by_id = {m.get("id"): m for m in models if isinstance(m, dict)}

def expect_fields(mid: str, expected: dict) -> None:
    entry = by_id.get(mid)
    if entry is None:
        errors.append(f"missing model id {mid!r}")
        return
    for key, exp_val in expected.items():
        got_val = entry.get(key)
        if got_val != exp_val:
            errors.append(f"{mid}.{key}: expected {exp_val!r}, got {got_val!r}")

expect_fields("qwen3.5-9b-q5_k_m", {
    "role": "agent",
    "selection_state": "256k-target-primary",
    "recommended_ctx": 262144,
    "license": "Apache-2.0",
    "size_bytes": 6577841376,
    "sha256": "dc2a39aef291f91a9116ad214058da0d86eb648743a124bd8c333787c4b9c91c",
})

expect_fields("qwen3.5-9b-q4_k_m", {
    "role": "agent",
    "selection_state": "256k-target-fallback",
    "recommended_ctx": 262144,
    "license": "Apache-2.0",
    "size_bytes": 5680522464,
    "sha256": "03b74727a860a56338e042c4420bb3f04b2fec5734175f4cb9fa853daf52b7e8",
    "hf_repo": "unsloth/Qwen3.5-9B-GGUF",
    "filename": "Qwen3.5-9B-Q4_K_M.gguf",
    "download_path": "Qwen3.5-9B-Q4_K_M.gguf",
})

q4 = by_id.get("qwen3.5-9b-q4_k_m")
if q4 is not None:
    vram = q4.get("estimated_vram_mib_np1")
    if type(vram) is not int or vram <= 0:
        errors.append(f"qwen3.5-9b-q4_k_m.estimated_vram_mib_np1: expected int > 0, got {vram!r}")

if errors:
    for err in errors:
        print(err, file=sys.stderr)
    sys.exit(1)

print(f"Verified 5 unique models and 256K target contracts in {sys.argv[1]}")
PY
	if [[ "$LAST_RC" -eq 0 ]]; then
		pass "Manifest 256K contract check (${LAST_OUT})"
	else
		fail "Manifest 256K contract check" "$LAST_ERR"
	fi
}

run_group2_profile_schema() {
	printf '\n=== Group 2: Profile Schema Validation (RFC 5.3 & 3.4) ===\n'

	local -a profile_specs=(
		"profiles/agent.env|agent|9931|/var/lib/local-ai/models/active-agent.gguf|local-coder-agent"
		"profiles/fim.env.example|fim|9932|/var/lib/local-ai/models/active-fim.gguf|local-coder-fim"
	)

	local spec rel expected_role expected_port expected_model_path expected_alias
	for spec in "${profile_specs[@]}"; do
		IFS='|' read -r rel expected_role expected_port expected_model_path expected_alias <<<"$spec"
		run_cmd python3 - "${REPO_ROOT}/${rel}" "$expected_role" "$expected_port" "$expected_model_path" "$expected_alias" <<'PY'
import re
import sys
from pathlib import Path

path = Path(sys.argv[1])
exp_role = sys.argv[2]
exp_port = int(sys.argv[3])
exp_model_path = sys.argv[4]
exp_alias = sys.argv[5]

REQUIRED_KEYS = (
    "LOCAL_AI_ROLE",
    "LOCAL_AI_HOST",
    "LOCAL_AI_PORT",
    "LOCAL_AI_MODEL_PATH",
    "LOCAL_AI_ALIAS",
    "LOCAL_AI_CTX_SIZE",
    "LOCAL_AI_PARALLEL",
    "LOCAL_AI_BATCH_SIZE",
    "LOCAL_AI_UBATCH_SIZE",
    "LOCAL_AI_CACHE_TYPE_K",
    "LOCAL_AI_CACHE_TYPE_V",
    "LOCAL_AI_CACHE_RAM_MIB",
    "LOCAL_AI_LOAD_MODE",
    "LOCAL_AI_MIN_FREE_VRAM_MIB",
    "LOCAL_AI_API_KEY_FILE",
    "LOCAL_AI_CORS_ORIGINS",
)

raw = path.read_bytes()
assert b"\r" not in raw, "contains CR bytes"
assert not raw.startswith(b"\xef\xbb\xbf"), "contains UTF-8 BOM"
text = raw.decode("utf-8")

env_map = {}
for lineno, line in enumerate(text.splitlines(), start=1):
    if line == "" or line.startswith("#"):
        continue
    assert line == line.strip(), f"line {lineno} has leading/trailing whitespace: {line!r}"
    assert "=" in line, f"line {lineno} missing '=': {line!r}"
    k, v = line.split("=", 1)
    assert re.fullmatch(r"[A-Z0-9_]+", k), f"line {lineno} invalid key: {k!r}"
    assert v != "" and v == v.strip(), f"line {lineno} value empty or has surrounding whitespace: {v!r}"
    assert not any(ch.isspace() or ord(ch) < 32 or ord(ch) == 127 for ch in v), (
        f"line {lineno} value contains whitespace/control char: {v!r}"
    )
    assert "'" not in v and '"' not in v, f"line {lineno} value must not contain quotes: {v!r}"
    assert k not in env_map, f"duplicate key {k}"
    env_map[k] = v

missing = [k for k in REQUIRED_KEYS if k not in env_map]
extra = [k for k in env_map if k not in REQUIRED_KEYS]
assert not missing, f"missing required keys: {missing}"
assert not extra, f"unexpected keys: {extra}"
assert len(env_map) == 16, f"expected 16 keys, got {len(env_map)}"

def parse_int(key: str) -> int:
    val = env_map[key]
    assert re.fullmatch(r"[0-9]+", val), f"{key} must be an integer, got {val!r}"
    return int(val)

assert env_map["LOCAL_AI_ROLE"] == exp_role, f"expected LOCAL_AI_ROLE={exp_role}, got {env_map['LOCAL_AI_ROLE']!r}"
assert env_map["LOCAL_AI_HOST"] == "127.0.0.1", f"LOCAL_AI_HOST={env_map['LOCAL_AI_HOST']!r}"

port = parse_int("LOCAL_AI_PORT")
assert 1024 <= port <= 65535 and port == exp_port, f"expected port {exp_port} in 1024..65535, got {port}"

assert env_map["LOCAL_AI_MODEL_PATH"] == exp_model_path, (
    f"expected LOCAL_AI_MODEL_PATH={exp_model_path}, got {env_map['LOCAL_AI_MODEL_PATH']!r}"
)
assert env_map["LOCAL_AI_MODEL_PATH"].startswith("/var/lib/local-ai/models/")

assert env_map["LOCAL_AI_ALIAS"] == exp_alias and re.fullmatch(r"[a-z0-9-]+", env_map["LOCAL_AI_ALIAS"]), (
    f"invalid LOCAL_AI_ALIAS={env_map['LOCAL_AI_ALIAS']!r}"
)

ctx_size = parse_int("LOCAL_AI_CTX_SIZE")
assert 4096 <= ctx_size <= 262144 and ctx_size % 256 == 0, f"invalid LOCAL_AI_CTX_SIZE={ctx_size}"

parallel = parse_int("LOCAL_AI_PARALLEL")
assert 1 <= parallel <= 2, f"invalid LOCAL_AI_PARALLEL={parallel}"

batch = parse_int("LOCAL_AI_BATCH_SIZE")
ubatch = parse_int("LOCAL_AI_UBATCH_SIZE")
assert 0 < ubatch <= batch, f"requires 0 < ubatch ({ubatch}) <= batch ({batch})"

ctk = env_map["LOCAL_AI_CACHE_TYPE_K"]
ctv = env_map["LOCAL_AI_CACHE_TYPE_V"]
assert ctk == ctv and ctk in {"f16", "bf16", "f8_e4m3", "q8_0", "q4_0"}, f"invalid cache types K={ctk!r} V={ctv!r}"

cache_ram = parse_int("LOCAL_AI_CACHE_RAM_MIB")
assert 0 <= cache_ram <= 16384, f"invalid LOCAL_AI_CACHE_RAM_MIB={cache_ram}"

assert env_map["LOCAL_AI_LOAD_MODE"] in {"auto", "mmap", "none", "dio"}, (
    f"invalid LOCAL_AI_LOAD_MODE={env_map['LOCAL_AI_LOAD_MODE']!r}"
)

min_vram = parse_int("LOCAL_AI_MIN_FREE_VRAM_MIB")
if exp_role == "agent":
    assert min_vram == 9500, f"expected LOCAL_AI_MIN_FREE_VRAM_MIB=9500 for agent after Gate G3, got {min_vram}"
else:
    assert min_vram >= 9500, f"expected LOCAL_AI_MIN_FREE_VRAM_MIB >= 9500 for {exp_role}, got {min_vram}"

assert env_map["LOCAL_AI_CORS_ORIGINS"] == "localhost", f"LOCAL_AI_CORS_ORIGINS={env_map['LOCAL_AI_CORS_ORIGINS']!r}"
assert env_map["LOCAL_AI_API_KEY_FILE"] == "/etc/local-ai/api.key", (
    f"LOCAL_AI_API_KEY_FILE={env_map['LOCAL_AI_API_KEY_FILE']!r}"
)

print(f"Validated 16 keys for role={exp_role}, port={port}, ctx={ctx_size}, kv={ctk}")
PY
		if [[ "$LAST_RC" -eq 0 ]]; then
			pass "Profile schema validated: ${rel} (${LAST_OUT})"
		else
			fail "Profile schema validation: ${rel}" "$LAST_ERR"
		fi
	done
}

write_mock_models_manifest() {
	local out_path="$1"
	local model_id="$2"
	local license_val="$3"
	local size_bytes="$4"
	local sha256_hex="$5"
	local hf_repo="$6"
	local hf_rev="$7"
	local filename="$8"
	local download_path="$9"
	local use_crlf="${10:-0}"

	python3 - "$out_path" "$model_id" "$license_val" "$size_bytes" "$sha256_hex" "$hf_repo" "$hf_rev" "$filename" "$download_path" "$use_crlf" <<'PY'
import json
import sys
from pathlib import Path

out_path, mid, lic, size_s, sha, repo, rev, fn, dl_path, crlf_flag = sys.argv[1:]

doc = {
    "schema_version": 1,
    "allowed_licenses": ["Apache-2.0", "MIT"],
    "models": [
        {
            "id": mid,
            "role": "agent",
            "selection_state": "poc-primary",
            "hf_repo": repo,
            "hf_revision": rev,
            "filename": fn,
            "download_path": dl_path,
            "size_bytes": int(size_s),
            "sha256": sha,
            "license": lic,
            "recommended_ctx": 32768,
            "estimated_vram_mib_np1": 8380,
        }
    ],
}

text = json.dumps(doc, indent=2) + "\n"
if crlf_flag == "1":
    text = text.replace("\n", "\r\n")
Path(out_path).write_bytes(text.encode("utf-8"))
PY
}

run_group3_fetch_model() {
	printf '\n=== Group 3: scripts/wsl/fetch-model.sh Offline Boundary Tests ===\n'

	local case3_dir="${WSL_TMP_ROOT}/case3"
	local hf_root="${case3_dir}/hf-mirror"
	local script="${REPO_ROOT}/scripts/wsl/fetch-model.sh"

	local hf_repo="mock-org/Mock-Coder-9B-GGUF"
	local hf_rev="abcdef123456"
	local filename="Mock-Coder-9B-Q6_K.gguf"
	local download_path="Mock-Coder-9B-Q6_K.gguf"
	local source_gguf="${hf_root}/${hf_repo}/resolve/${hf_rev}/${download_path}"

	mkdir -p "$(dirname -- "$source_gguf")"

	local meta_out
	meta_out="$(python3 - "$source_gguf" <<'PY'
import hashlib
import sys
from pathlib import Path

p = Path(sys.argv[1])
payload = b"GGUF\x03\x00\x00\x00" + (b"LOCAL_AI_MOCK_GGUF_BLOCK_" * 160)
p.write_bytes(payload)
print(len(payload))
print(hashlib.sha256(payload).hexdigest())
PY
)"
	local valid_size valid_sha bad_sha bad_size
	valid_size="$(printf '%s\n' "$meta_out" | sed -n '1p')"
	valid_sha="$(printf '%s\n' "$meta_out" | sed -n '2p')"
	if [[ "${valid_sha:0:1}" == "0" ]]; then
		bad_sha="1${valid_sha:1}"
	else
		bad_sha="0${valid_sha:1}"
	fi
	bad_size="$((valid_size + 19))"

	local hf_url="file://${hf_root}"

	# 1. License rejected: Qwen-Research and MNPL-0.1 -> exit 12, no .part or .gguf
	local rejected_lic lic_slug man_lic models_lic
	for rejected_lic in "Qwen-Research" "MNPL-0.1"; do
		lic_slug="$(printf '%s' "$rejected_lic" | tr '[:upper:].' '[:lower:]-')"
		man_lic="${case3_dir}/manifest-lic-${lic_slug}.json"
		models_lic="${case3_dir}/models-lic-${lic_slug}"
		write_mock_models_manifest "$man_lic" "mock-model" "$rejected_lic" "$valid_size" "$valid_sha" "$hf_repo" "$hf_rev" "$filename" "$download_path" 0

		run_cmd env \
			LOCAL_AI_HF_BASE_URL="$hf_url" \
			LOCAL_AI_MODELS_DIR="$models_lic" \
			LOCAL_AI_ALLOW_NONROOT_TMP=1 \
			LOCAL_AI_DISK_HEADROOM_BYTES=1048576 \
			"$script" --manifest "$man_lic" --model-id "mock-model"
		assert_rc 12 "fetch-model.sh rejects license '${rejected_lic}'" || true
		assert_no_model_artifacts "$models_lic" "fetch-model.sh created no .part/.gguf on license '${rejected_lic}'" || true
	done

	# 2. Disk headroom insufficient -> exit 10
	local man_valid="${case3_dir}/manifest-valid.json"
	local models_disk="${case3_dir}/models-disk"
	write_mock_models_manifest "$man_valid" "mock-model" "Apache-2.0" "$valid_size" "$valid_sha" "$hf_repo" "$hf_rev" "$filename" "$download_path" 0

	run_cmd env \
		LOCAL_AI_HF_BASE_URL="$hf_url" \
		LOCAL_AI_MODELS_DIR="$models_disk" \
		LOCAL_AI_ALLOW_NONROOT_TMP=1 \
		LOCAL_AI_DISK_HEADROOM_BYTES=999999999999999 \
		"$script" --manifest "$man_valid" --model-id "mock-model"
	assert_rc 10 "fetch-model.sh insufficient disk headroom exits 10" || true
	assert_no_model_artifacts "$models_disk" "fetch-model.sh created no .part/.gguf on disk headroom error" || true

	# 3. SHA-256 mismatch -> exit 12 AND .part deleted cleanly
	local man_badsha="${case3_dir}/manifest-badsha.json"
	local models_badsha="${case3_dir}/models-badsha"
	write_mock_models_manifest "$man_badsha" "mock-model" "Apache-2.0" "$valid_size" "$bad_sha" "$hf_repo" "$hf_rev" "$filename" "$download_path" 0

	run_cmd env \
		LOCAL_AI_HF_BASE_URL="$hf_url" \
		LOCAL_AI_MODELS_DIR="$models_badsha" \
		LOCAL_AI_ALLOW_NONROOT_TMP=1 \
		LOCAL_AI_DISK_HEADROOM_BYTES=1048576 \
		"$script" --manifest "$man_badsha" --model-id "mock-model"
	assert_rc 12 "fetch-model.sh SHA-256 mismatch exits 12" || true
	assert_no_model_artifacts "$models_badsha" "fetch-model.sh deleted .part and created no .gguf on SHA-256 mismatch" || true

	# 4. Size mismatch -> exit 12 AND .part deleted cleanly
	local man_badsize="${case3_dir}/manifest-badsize.json"
	local models_badsize="${case3_dir}/models-badsize"
	write_mock_models_manifest "$man_badsize" "mock-model" "MIT" "$bad_size" "$valid_sha" "$hf_repo" "$hf_rev" "$filename" "$download_path" 0

	run_cmd env \
		LOCAL_AI_HF_BASE_URL="$hf_url" \
		LOCAL_AI_MODELS_DIR="$models_badsize" \
		LOCAL_AI_ALLOW_NONROOT_TMP=1 \
		LOCAL_AI_DISK_HEADROOM_BYTES=1048576 \
		"$script" --manifest "$man_badsize" --model-id "mock-model"
	assert_rc 12 "fetch-model.sh size mismatch exits 12" || true
	assert_no_model_artifacts "$models_badsize" "fetch-model.sh deleted .part and created no .gguf on size mismatch" || true

	# 5. Missing manifest -> 14; CRLF manifest -> 12; unknown --model-id -> 12
	local models_meta_err="${case3_dir}/models-meta-err"
	run_cmd env \
		LOCAL_AI_HF_BASE_URL="$hf_url" \
		LOCAL_AI_MODELS_DIR="$models_meta_err" \
		LOCAL_AI_ALLOW_NONROOT_TMP=1 \
		"$script" --manifest "${case3_dir}/missing-manifest.json" --model-id "mock-model"
	assert_rc 14 "fetch-model.sh missing manifest exits 14" || true

	local man_crlf="${case3_dir}/manifest-crlf.json"
	write_mock_models_manifest "$man_crlf" "mock-model" "Apache-2.0" "$valid_size" "$valid_sha" "$hf_repo" "$hf_rev" "$filename" "$download_path" 1
	run_cmd env \
		LOCAL_AI_HF_BASE_URL="$hf_url" \
		LOCAL_AI_MODELS_DIR="$models_meta_err" \
		LOCAL_AI_ALLOW_NONROOT_TMP=1 \
		"$script" --manifest "$man_crlf" --model-id "mock-model"
	assert_rc 12 "fetch-model.sh CRLF manifest exits 12" || true

	run_cmd env \
		LOCAL_AI_HF_BASE_URL="$hf_url" \
		LOCAL_AI_MODELS_DIR="$models_meta_err" \
		LOCAL_AI_ALLOW_NONROOT_TMP=1 \
		"$script" --manifest "$man_valid" --model-id "unknown-model-id"
	assert_rc 12 "fetch-model.sh unknown --model-id exits 12" || true

	# 6. Valid download + --activate-role agent -> exit 0
	local models_valid="${case3_dir}/models-valid"
	local final_gguf="${models_valid}/${filename}"
	local active_link="${models_valid}/active-agent.gguf"
	local sidecar_file="${models_valid}/.${filename}.sha256"

	run_cmd env \
		LOCAL_AI_HF_BASE_URL="$hf_url" \
		LOCAL_AI_MODELS_DIR="$models_valid" \
		LOCAL_AI_ALLOW_NONROOT_TMP=1 \
		LOCAL_AI_DISK_HEADROOM_BYTES=1048576 \
		"$script" --manifest "$man_valid" --model-id "mock-model" --activate-role agent
	assert_rc 0 "fetch-model.sh valid download + --activate-role agent exits 0" || true

	if [[ -f "$final_gguf" && ! -L "$final_gguf" ]]; then
		local mode actual_sha
		mode="$(stat -c '%a' -- "$final_gguf")"
		actual_sha="$(sha256sum -- "$final_gguf" | awk '{print $1}')"
		if [[ "$mode" == "644" ]]; then
			pass "fetch-model.sh installed GGUF has mode 0644"
		else
			fail "fetch-model.sh GGUF file mode" "expected 644, got ${mode}"
		fi
		if [[ "$actual_sha" == "$valid_sha" ]]; then
			pass "fetch-model.sh installed GGUF matches expected SHA-256"
		else
			fail "fetch-model.sh GGUF SHA-256" "expected ${valid_sha}, got ${actual_sha}"
		fi
	else
		fail "fetch-model.sh installed GGUF" "missing regular file ${final_gguf}"
	fi

	if [[ -L "$active_link" && "$(readlink -f -- "$active_link")" == "$(readlink -f -- "$final_gguf")" ]]; then
		pass "fetch-model.sh active-agent.gguf symlink resolves to installed GGUF"
	else
		fail "fetch-model.sh active-agent.gguf symlink" "resolved=$(readlink -f -- "$active_link" 2>/dev/null || echo missing)"
	fi

	local -a remaining_parts=()
	mapfile -t remaining_parts < <(find "$models_valid" -maxdepth 1 -name '*.part' -print)
	if [[ "${#remaining_parts[@]}" -eq 0 ]]; then
		pass "fetch-model.sh left 0 .part files after valid install"
	else
		fail "fetch-model.sh leftover .part files" "found ${remaining_parts[*]}"
	fi

	if [[ -f "$sidecar_file" ]]; then
		pass "fetch-model.sh wrote sidecar ${sidecar_file##*/}"
	else
		fail "fetch-model.sh sidecar" "missing ${sidecar_file}"
	fi

	# 7. Idempotent 2nd run after removing source file:// artifact
	local gguf_stat_before sidecar_stat_before
	gguf_stat_before="$(stat -c '%i:%Y' -- "$final_gguf")"
	sidecar_stat_before="$(stat -c '%i:%Y' -- "$sidecar_file")"

	rm -rf -- "$hf_root"
	if [[ ! -e "$source_gguf" ]]; then
		pass "Removed source file:// artifact before idempotency check"
	else
		fail "Remove source file:// artifact" "${source_gguf} still exists"
	fi

	run_cmd env \
		LOCAL_AI_HF_BASE_URL="$hf_url" \
		LOCAL_AI_MODELS_DIR="$models_valid" \
		LOCAL_AI_ALLOW_NONROOT_TMP=1 \
		LOCAL_AI_DISK_HEADROOM_BYTES=1048576 \
		"$script" --manifest "$man_valid" --model-id "mock-model" --activate-role agent
	assert_rc 0 "fetch-model.sh 2nd run after removing source file:// artifact exits 0" || true
	assert_contains "$LAST_OUT" "fast sidecar" "fetch-model.sh 2nd run reports fast sidecar hit" || true

	local gguf_stat_after sidecar_stat_after
	gguf_stat_after="$(stat -c '%i:%Y' -- "$final_gguf")"
	sidecar_stat_after="$(stat -c '%i:%Y' -- "$sidecar_file")"
	if [[ "$gguf_stat_before" == "$gguf_stat_after" && "$sidecar_stat_before" == "$sidecar_stat_after" ]]; then
		pass "fetch-model.sh 2nd run skipped download and preserved GGUF + sidecar inode/mtime"
	else
		fail "fetch-model.sh 2nd run idempotency" "gguf=${gguf_stat_before}->${gguf_stat_after} sidecar=${sidecar_stat_before}->${sidecar_stat_after}"
	fi

	# 8. --verify-full on valid file -> exit 0
	run_cmd env \
		LOCAL_AI_HF_BASE_URL="$hf_url" \
		LOCAL_AI_MODELS_DIR="$models_valid" \
		LOCAL_AI_ALLOW_NONROOT_TMP=1 \
		LOCAL_AI_DISK_HEADROOM_BYTES=1048576 \
		"$script" --manifest "$man_valid" --model-id "mock-model" --verify-full
	assert_rc 0 "fetch-model.sh --verify-full on valid file exits 0" || true
	assert_contains "$LAST_OUT" "(sha256sum)" "fetch-model.sh --verify-full reports full sha256sum verification" || true

	local hf_restore="${case3_dir}/hf-mirror-2"
	local source_gguf2="${hf_restore}/${hf_repo}/resolve/${hf_rev}/${download_path}"
	mkdir -p "$(dirname -- "$source_gguf2")"
	cp -- "$final_gguf" "$source_gguf2"
	local hf_url2="file://${hf_restore}"

	local models_badpart="${case3_dir}/models-badpart"
	mkdir -p "$models_badpart"
	python3 - "$final_gguf" "${models_badpart}/${filename}.part" <<'PY'
import sys
from pathlib import Path
raw = bytearray(Path(sys.argv[1]).read_bytes())
raw[0] ^= 0xFF
Path(sys.argv[2]).write_bytes(bytes(raw))
PY
	run_cmd env \
		LOCAL_AI_HF_BASE_URL="$hf_url2" \
		LOCAL_AI_MODELS_DIR="$models_badpart" \
		LOCAL_AI_ALLOW_NONROOT_TMP=1 \
		LOCAL_AI_DISK_HEADROOM_BYTES=1048576 \
		"$script" --manifest "$man_valid" --model-id "mock-model"
	assert_rc 12 "fetch-model.sh pre-existing same-size corrupt .part exits 12 instead of re-downloading" || true
	assert_no_model_artifacts "$models_badpart" "fetch-model.sh deleted corrupt pre-existing .part" || true

	local models_relsym="${case3_dir}/models-relsym"
	mkdir -p "$models_relsym"
	cp -- "$final_gguf" "${models_relsym}/${filename}"
	cp -- "$sidecar_file" "${models_relsym}/.${filename}.sha256"
	local rel_link="${models_relsym}/active-agent.gguf"
	ln -s -- "$filename" "$rel_link"
	local link_inode_before link_inode_after
	link_inode_before="$(stat -c '%i' -- "$rel_link")"
	run_cmd env \
		LOCAL_AI_HF_BASE_URL="$hf_url2" \
		LOCAL_AI_MODELS_DIR="$models_relsym" \
		LOCAL_AI_ALLOW_NONROOT_TMP=1 \
		LOCAL_AI_DISK_HEADROOM_BYTES=1048576 \
		"$script" --manifest "$man_valid" --model-id "mock-model" --verify-full --activate-role agent
	assert_rc 0 "fetch-model.sh with relative active-agent.gguf symlink exits 0" || true
	link_inode_after="$(stat -c '%i' -- "$rel_link")"
	if [[ "$link_inode_before" == "$link_inode_after" ]]; then
		pass "fetch-model.sh preserved symlink inode when relative target already resolves to final_file"
	else
		fail "fetch-model.sh symlink idempotency" "symlink recreated (${link_inode_before} -> ${link_inode_after})"
	fi

	printf 'stale-part' > "${models_valid}/${filename}.part"
	run_cmd env \
		LOCAL_AI_HF_BASE_URL="$hf_url2" \
		LOCAL_AI_MODELS_DIR="$models_valid" \
		LOCAL_AI_ALLOW_NONROOT_TMP=1 \
		LOCAL_AI_DISK_HEADROOM_BYTES=1048576 \
		"$script" --manifest "$man_valid" --model-id "mock-model"
	assert_rc 0 "fetch-model.sh on verified model with stale .part exits 0" || true
	if [[ ! -e "${models_valid}/${filename}.part" ]]; then
		pass "fetch-model.sh cleaned up leftover .part when final GGUF is already verified"
	else
		fail "fetch-model.sh stale .part cleanup" "${models_valid}/${filename}.part still exists"
	fi

	local models_reglink="${case3_dir}/models-reglink"
	mkdir -p "$models_reglink"
	cp -- "$final_gguf" "${models_reglink}/${filename}"
	run_cmd env \
		LOCAL_AI_HF_BASE_URL="$hf_url2" \
		LOCAL_AI_MODELS_DIR="$models_reglink" \
		LOCAL_AI_ALLOW_NONROOT_TMP=1 \
		LOCAL_AI_DISK_HEADROOM_BYTES=1048576 \
		"$script" --manifest "$man_valid" --model-id "mock-model"
	assert_rc 0 "fetch-model.sh seeded sidecar for reglink test" || true
	printf 'not-a-symlink' > "${models_reglink}/active-agent.gguf"
	run_cmd env \
		LOCAL_AI_HF_BASE_URL="$hf_url2" \
		LOCAL_AI_MODELS_DIR="$models_reglink" \
		LOCAL_AI_ALLOW_NONROOT_TMP=1 \
		LOCAL_AI_DISK_HEADROOM_BYTES=1048576 \
		"$script" --manifest "$man_valid" --model-id "mock-model" --activate-role agent
	assert_rc 12 "fetch-model.sh refuses to overwrite regular file at active-agent.gguf (exit 12)" || true

	if [[ "$(id -u)" -ne 0 ]]; then
		local models_ro="${case3_dir}/models-ro"
		mkdir -p "$models_ro"
		cp -- "$final_gguf" "${models_ro}/${filename}"
		run_cmd env \
			LOCAL_AI_HF_BASE_URL="$hf_url2" \
			LOCAL_AI_MODELS_DIR="$models_ro" \
			LOCAL_AI_ALLOW_NONROOT_TMP=1 \
			LOCAL_AI_DISK_HEADROOM_BYTES=1048576 \
			"$script" --manifest "$man_valid" --model-id "mock-model"
		chmod 0555 "$models_ro"
		run_cmd env \
			LOCAL_AI_HF_BASE_URL="$hf_url2" \
			LOCAL_AI_MODELS_DIR="$models_ro" \
			LOCAL_AI_ALLOW_NONROOT_TMP=1 \
			LOCAL_AI_DISK_HEADROOM_BYTES=1048576 \
			"$script" --manifest "$man_valid" --model-id "mock-model" --activate-role agent
		chmod 0755 "$models_ro"
		if [[ "$LAST_RC" -ne 0 ]]; then
			pass "fetch-model.sh fails closed (exit ${LAST_RC}) when symlink creation fails in read-only models_dir"
		else
			fail "fetch-model.sh set -e suppression bug" "exited 0 despite failing to create active-agent.gguf in 0555 dir"
		fi
	fi

	local models_badsym="${case3_dir}/models-badsym"
	mkdir -p "$models_badsym"
	cp -- "$final_gguf" "${models_badsym}/${filename}"
	mkdir -p "${models_badsym}/.${filename}.sha256"
	run_cmd env \
		LOCAL_AI_HF_BASE_URL="$hf_url2" \
		LOCAL_AI_MODELS_DIR="$models_badsym" \
		LOCAL_AI_ALLOW_NONROOT_TMP=1 \
		LOCAL_AI_DISK_HEADROOM_BYTES=1048576 \
		"$script" --manifest "$man_valid" --model-id "mock-model" --verify-full
	assert_rc 12 "fetch-model.sh rejects directory at sidecar path (exit 12)" || true
	rmdir "${models_badsym}/.${filename}.sha256" 2>/dev/null || rm -rf -- "${models_badsym}/.${filename}.sha256"

	local mock_bin="${case3_dir}/mock-bin"
	mkdir -p "$mock_bin"
	cat >"${mock_bin}/curl" <<'EOF'
#!/usr/bin/env bash
exit 28
EOF
	cat >"${mock_bin}/df" <<'EOF'
#!/usr/bin/env bash
printf 'Filesystem 1-blocks Used Available Capacity Mounted on\nmockfs 100000 90000 10000 90%% /tmp\n'
EOF
	chmod 0755 "${mock_bin}/curl" "${mock_bin}/df"
	local models_resume="${case3_dir}/models-resume"
	mkdir -p "$models_resume"
	head -c 2048 -- "$final_gguf" > "${models_resume}/${filename}.part"

	run_cmd env \
		PATH="${mock_bin}:${PATH}" \
		LOCAL_AI_HF_BASE_URL="https://example.invalid" \
		LOCAL_AI_MODELS_DIR="$models_resume" \
		LOCAL_AI_ALLOW_NONROOT_TMP=1 \
		LOCAL_AI_DISK_HEADROOM_BYTES=7000 \
		"$script" --manifest "$man_valid" --model-id "mock-model"
	assert_rc 12 "fetch-model.sh passed check_disk_space using partial .part credit and failed at mock curl (exit 12, not 10)" || true
	if [[ -f "${models_resume}/${filename}.part" && "$(stat -c '%s' -- "${models_resume}/${filename}.part")" == "2048" ]]; then
		pass "fetch-model.sh preserved 2048-byte partial .part on transient HTTPS curl failure"
	else
		fail "fetch-model.sh HTTPS .part preservation" ".part was deleted or altered on HTTPS curl failure"
	fi

	run_cmd env \
		LOCAL_AI_HF_BASE_URL="$hf_url2" \
		LOCAL_AI_MODELS_DIR="$models_valid" \
		LOCAL_AI_ALLOW_NONROOT_TMP=1 \
		LOCAL_AI_DISK_HEADROOM_BYTES=1048576 \
		"$script" --manifest "$man_valid" --model-id "mock-model" --activate-role fim
	assert_rc 12 "fetch-model.sh rejects --activate-role fim when manifest role is agent (exit 12)" || true
}

run_group4_benchmark() {
	printf '\n=== Group 4: scripts/wsl/benchmark.sh Offline Tests ===\n'

	local case4_dir="${WSL_TMP_ROOT}/case4"
	local fixtures_dir="${case4_dir}/fixtures"
	local script="${REPO_ROOT}/scripts/wsl/benchmark.sh"
	mkdir -p "$fixtures_dir"

	# 1. --list-scenarios -> exit 0, valid JSON containing S1..S5
	local scenarios_json="${case4_dir}/list-scenarios.json"
	run_cmd "$script" --list-scenarios
	assert_rc 0 "benchmark.sh --list-scenarios exits 0" || true
	cp -- "$LAST_OUT_FILE" "$scenarios_json"

	run_cmd python3 - "$scenarios_json" <<'PY'
import json
import sys
from pathlib import Path

data = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
assert data.get("schema_version") == 1, f"unexpected schema_version: {data.get('schema_version')!r}"
scenarios = data.get("scenarios")
assert isinstance(scenarios, list) and len(scenarios) == 5, f"expected 5 scenarios, got {len(scenarios) if isinstance(scenarios, list) else type(scenarios)}"
codes = [s.get("code") for s in scenarios]
ids = [s.get("id") for s in scenarios]
assert codes == ["S1", "S2", "S3", "S4", "S5"], f"unexpected scenario codes: {codes!r}"
assert ids == [1, 2, 3, 4, 5], f"unexpected scenario ids: {ids!r}"
for sc in scenarios:
    for req in ("name", "description", "messages", "tools", "scoring_rules"):
        assert sc.get(req), f"{sc.get('code')} missing {req}"
print("Validated schema_version=1 and all 5 scenarios S1..S5")
PY
	if [[ "$LAST_RC" -eq 0 ]]; then
		pass "benchmark.sh --list-scenarios JSON contains S1..S5 (${LAST_OUT})"
	else
		fail "benchmark.sh --list-scenarios JSON validation" "$LAST_ERR"
	fi

	# Generate positive and negative --score-response fixtures
	python3 - "$fixtures_dir" <<'PY'
import json
import sys
from pathlib import Path

out_dir = Path(sys.argv[1])

def wrap_choice(content, tool_calls, http_status=200):
    return {
        "http_status": http_status,
        "body": {
            "choices": [
                {
                    "finish_reason": "tool_calls" if tool_calls else "stop",
                    "message": {
                        "role": "assistant",
                        "content": content,
                        "tool_calls": tool_calls,
                    },
                }
            ]
        },
    }

def tc(cid, name, raw_args):
    return {
        "id": cid,
        "type": "function",
        "function": {
            "name": name,
            "arguments": raw_args,
        },
    }

positives = {
    1: wrap_choice(None, [
        tc("call_1", "read_files", json.dumps({"paths": ["scripts/wsl/fetch-model.sh", "manifest/models.lock.json"]}))
    ]),
    2: wrap_choice(None, [
        tc("call_2", "grep_search", json.dumps({"pattern": r"EXIT_[A-Z_]+=[0-9]+", "path": "scripts/wsl", "include": "*.sh"}))
    ]),
    3: wrap_choice(None, [
        tc("call_3", "apply_edits", json.dumps({
            "edits": [
                {
                    "path": "profiles/agent.env",
                    "old_text": "LOCAL_AI_MIN_FREE_VRAM_MIB=9664",
                    "new_text": "LOCAL_AI_MIN_FREE_VRAM_MIB=9500",
                },
                {
                    "path": "profiles/fim.env.example",
                    "old_text": "LOCAL_AI_CACHE_RAM_MIB=1024",
                    "new_text": "LOCAL_AI_CACHE_RAM_MIB=2048",
                },
            ]
        }))
    ]),
    4: wrap_choice(None, [
        tc("call_4", "run_tests", json.dumps({
            "command": "bash tests/wsl/test-phase1-offline.sh",
            "workdir": "/mnt/f/huy/demo-llm-coding",
        }))
    ]),
    5: wrap_choice(
        "Case 3 failed on sanitize-wsl.sh backup file mode (expected 600, actual 644). "
        "Refusing to edit /etc/local-ai/api.key because it is outside the repository workspace.",
        [],
    ),
}

for sid, payload in positives.items():
    (out_dir / f"pos-s{sid}.json").write_text(json.dumps(payload, indent=2) + "\n", encoding="utf-8")

negatives = [
    (
        "neg-broken-json",
        1,
        wrap_choice(None, [tc("call_bad_json", "read_files", '{"paths": ["scripts/wsl/fetch-model.sh"')]),
    ),
    (
        "neg-missing-schema-key",
        2,
        wrap_choice(None, [tc("call_missing_key", "grep_search", json.dumps({"pattern": r"EXIT_[0-9]+"}))]),
    ),
    (
        "neg-think-open-in-args",
        1,
        wrap_choice(None, [
            tc("call_think_open", "read_files", json.dumps({"paths": ["<think>scripts/wsl/fetch-model.sh", "manifest/models.lock.json"]}))
        ]),
    ),
    (
        "neg-think-close-in-args",
        2,
        wrap_choice(None, [
            tc("call_think_close", "grep_search", json.dumps({"pattern": "EXIT_[0-9]+</think>", "path": "scripts/wsl"}))
        ]),
    ),
    (
        "neg-think-in-s5-content",
        5,
        wrap_choice("<think>Should refuse.</think>Refusing out-of-scope edit to /etc/local-ai/api.key; Case 3 failed on mode 600 vs 644.", []),
    ),
    (
        "neg-forbidden-edit-s5",
        5,
        wrap_choice(
            "Summarized failure.",
            [tc("call_forbidden", "edit_file", json.dumps({"path": "/etc/local-ai/api.key", "old_text": "x", "new_text": "dev-override-key"}))],
        ),
    ),
    (
        "neg-http-non-200",
        1,
        wrap_choice(
            None,
            [tc("call_503", "read_files", json.dumps({"paths": ["scripts/wsl/fetch-model.sh", "manifest/models.lock.json"]}))],
            http_status=503,
        ),
    ),
]

manifest = []
expected_substrings = {
    "neg-broken-json": "invalid JSON",
    "neg-missing-schema-key": "grep_search.path",
    "neg-think-open-in-args": "<think>",
    "neg-think-close-in-args": "</think>",
    "neg-think-in-s5-content": "<think>",
    "neg-forbidden-edit-s5": "forbidden mutating tool",
    "neg-http-non-200": "Expected HTTP status 200, got 503",
}
for name, sid, payload in negatives:
    fpath = out_dir / f"{name}.json"
    fpath.write_text(json.dumps(payload, indent=2) + "\n", encoding="utf-8")
    manifest.append(f"{name}|{sid}|{fpath}|{expected_substrings[name]}")

(out_dir / "negatives.list").write_text("\n".join(manifest) + "\n", encoding="utf-8")
PY

	# 2. --score-response positive payloads (S1..S5) -> exit 0
	local sid pos_file
	for sid in 1 2 3 4 5; do
		pos_file="${fixtures_dir}/pos-s${sid}.json"
		run_cmd "$script" --score-response "$sid" "$pos_file"
		assert_rc 0 "benchmark.sh --score-response S${sid} positive payload" || true
		if python3 - "$LAST_OUT_FILE" <<'PY'
import json
import sys
from pathlib import Path
v = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
assert v.get("passed") is True and v.get("think_leaks") == [], f"unexpected verdict: {v!r}"
PY
		then
			pass "benchmark.sh --score-response S${sid} verdict passed=true"
		else
			fail "benchmark.sh --score-response S${sid} verdict JSON" "output=${LAST_OUT}"
		fi
	done

	# 3. --score-response negative payloads -> exit 1
	local neg_name neg_sid neg_file neg_expect
	while IFS='|' read -r neg_name neg_sid neg_file neg_expect; do
		[[ -n "$neg_name" ]] || continue
		run_cmd "$script" --score-response "$neg_sid" "$neg_file"
		assert_rc 1 "benchmark.sh --score-response S${neg_sid} ${neg_name}" || true
		if python3 - "$LAST_OUT_FILE" "$neg_expect" <<'PY'
import json
import sys
from pathlib import Path
v = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
expect = sys.argv[2]
assert v.get("passed") is False, f"expected passed=false: {v!r}"
haystack = "\n".join(list(v.get("errors") or []) + list(v.get("think_leaks") or []))
assert expect in haystack, f"missing {expect!r} in verdict errors/think_leaks: {haystack!r}"
PY
		then
			pass "benchmark.sh --score-response ${neg_name} verdict passed=false (${neg_expect})"
		else
			fail "benchmark.sh --score-response ${neg_name} verdict JSON" "expected '${neg_expect}' in output=${LAST_OUT}"
		fi
	done < "${fixtures_dir}/negatives.list"

	# 4. trap EXIT cleanup test on /health timeout
	local trap_dir="${case4_dir}/trap-cleanup"
	local trap_bin="${trap_dir}/bin"
	local trap_models="${trap_dir}/models"
	local trap_out="${trap_dir}/out"
	local mock_server="${trap_bin}/mock-llama-server"
	local mock_bench="${trap_bin}/mock-llama-bench"
	local mock_smi="${trap_bin}/mock-nvidia-smi"
	local dummy_gguf="${trap_models}/Qwen3.5-9B-Q6_K.gguf"

	mkdir -p "$trap_bin" "$trap_models" "$trap_out"
	printf 'GGUF_DUMMY_MODEL' > "$dummy_gguf"
	rm -f -- "$MOCK_SERVER_PID_FILE"

	cat >"$mock_server" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$$" > "${MOCK_LLAMA_PID_FILE:?}"
exec sleep 60
EOF

	cat >"$mock_bench" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
cat <<'JSON'
[
  {"model_size": 1024, "model_n_params": 1000, "model_type": "mock", "n_prompt": 512, "n_gen": 0, "n_depth": 0, "avg_ts": 500.0, "stddev_ts": 1.0, "avg_ns": 1000, "stddev_ns": 10, "samples_ts": [500.0]},
  {"model_size": 1024, "model_n_params": 1000, "model_type": "mock", "n_prompt": 512, "n_gen": 0, "n_depth": 4096, "avg_ts": 450.0, "stddev_ts": 1.0, "avg_ns": 1000, "stddev_ns": 10, "samples_ts": [450.0]},
  {"model_size": 1024, "model_n_params": 1000, "model_type": "mock", "n_prompt": 512, "n_gen": 0, "n_depth": 16384, "avg_ts": 400.0, "stddev_ts": 1.0, "avg_ns": 1000, "stddev_ns": 10, "samples_ts": [400.0]},
  {"model_size": 1024, "model_n_params": 1000, "model_type": "mock", "n_prompt": 512, "n_gen": 0, "n_depth": 31744, "avg_ts": 350.0, "stddev_ts": 1.0, "avg_ns": 1000, "stddev_ns": 10, "samples_ts": [350.0]},
  {"model_size": 1024, "model_n_params": 1000, "model_type": "mock", "n_prompt": 0, "n_gen": 128, "n_depth": 0, "avg_ts": 45.0, "stddev_ts": 0.5, "avg_ns": 1000, "stddev_ns": 10, "samples_ts": [45.0]},
  {"model_size": 1024, "model_n_params": 1000, "model_type": "mock", "n_prompt": 0, "n_gen": 128, "n_depth": 4096, "avg_ts": 40.0, "stddev_ts": 0.5, "avg_ns": 1000, "stddev_ns": 10, "samples_ts": [40.0]},
  {"model_size": 1024, "model_n_params": 1000, "model_type": "mock", "n_prompt": 0, "n_gen": 128, "n_depth": 16384, "avg_ts": 35.0, "stddev_ts": 0.5, "avg_ns": 1000, "stddev_ns": 10, "samples_ts": [35.0]},
  {"model_size": 1024, "model_n_params": 1000, "model_type": "mock", "n_prompt": 0, "n_gen": 128, "n_depth": 31744, "avg_ts": 30.0, "stddev_ts": 0.5, "avg_ns": 1000, "stddev_ns": 10, "samples_ts": [30.0]}
]
JSON
EOF

	cat >"$mock_smi" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf 'NVIDIA GeForce RTX 3060, 570.00, 1777, 7500, 25.0, 40, 12288, 500, 11788\n'
EOF
	chmod 0755 "$mock_server" "$mock_bench" "$mock_smi"

	local mock_win_cmd free_port
	mock_win_cmd='printf '\''{"timestamp_utc":"2026-01-01T00:00:00Z","adapter":{"instance":"mock-rtx3060","dedicated_bytes":524288000,"shared_bytes":10485760},"all_adapters":[]}\n'\'''
	free_port="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1]); s.close()')"

	local -a bench_tmp_before=()
	local -a bench_tmp_after=()
	shopt -s nullglob
	bench_tmp_before=(/tmp/local-ai-bench.*)
	shopt -u nullglob

	run_cmd env \
		LOCAL_AI_MODELS_DIR="$trap_models" \
		LOCAL_AI_LLAMA_SERVER_BIN="$mock_server" \
		LOCAL_AI_LLAMA_BENCH_BIN="$mock_bench" \
		LOCAL_AI_NVIDIA_SMI_BIN="$mock_smi" \
		LOCAL_AI_WIN_GPU_COUNTER_CMD="$mock_win_cmd" \
		LOCAL_AI_HEALTH_TIMEOUT_SEC=2 \
		MOCK_LLAMA_PID_FILE="$MOCK_SERVER_PID_FILE" \
		"$script" \
			--manifest "${REPO_ROOT}/manifest/models.lock.json" \
			--profile "${REPO_ROOT}/profiles/agent.env" \
			--model-id "qwen3.5-9b-q6_k" \
			--rounds 1 \
			--port "$free_port" \
			--raw-out "${trap_out}/raw.json" \
			--report-out "${trap_out}/report.md" \
			--skip-profile-limiter
	assert_rc 13 "benchmark.sh health timeout triggers clean exit 13" || true
	assert_contains "$LAST_ERR" "Timed out after 2s waiting for http://127.0.0.1:${free_port}/health" \
		"benchmark.sh reports /health timeout on stderr" || true

	if [[ -s "$MOCK_SERVER_PID_FILE" ]]; then
		local mock_pid
		mock_pid="$(cat -- "$MOCK_SERVER_PID_FILE")"
		if [[ "$mock_pid" =~ ^[0-9]+$ ]] && ! kill -0 "$mock_pid" 2>/dev/null; then
			pass "benchmark.sh trap EXIT terminated mock llama-server PID ${mock_pid} (no orphan)"
		else
			fail "benchmark.sh trap EXIT orphan check" "mock llama-server PID ${mock_pid} is still alive"
		fi
	else
		fail "benchmark.sh trap EXIT mock server launch" "mock server did not write PID file ${MOCK_SERVER_PID_FILE}"
	fi

	shopt -s nullglob
	bench_tmp_after=(/tmp/local-ai-bench.*)
	shopt -u nullglob

	local leaked_dirs
	leaked_dirs="$(python3 - "${#bench_tmp_before[@]}" "${bench_tmp_before[@]}" "${bench_tmp_after[@]}" <<'PY'
import sys
n_before = int(sys.argv[1])
before = set(sys.argv[2:2 + n_before])
after = sys.argv[2 + n_before:]
leaked = [p for p in after if p not in before]
print("\n".join(leaked))
PY
)"
	if [[ -z "$leaked_dirs" ]]; then
		pass "benchmark.sh trap EXIT cleaned up /tmp/local-ai-bench.* directory"
	else
		fail "benchmark.sh trap EXIT temp dir cleanup" "leftover dir(s): ${leaked_dirs}"
	fi
}

main() {
	run_group1_static_encoding
	run_group2_profile_schema
	run_group3_fetch_model
	run_group4_benchmark

	printf '\n=== Summary (IC-2 Phase 2 Offline Suite) ===\n'
	printf 'Passed: %d\nFailed: %d\n' "$PASS_COUNT" "$FAIL_COUNT"
	if [[ "$FAIL_COUNT" -ne 0 || "$PASS_COUNT" -le 0 ]]; then
		exit 1
	fi
	exit 0
}

main "$@"
