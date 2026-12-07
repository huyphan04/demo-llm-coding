#!/usr/bin/env bash
# Fail-closed ExecStartPre gate for llama-server. Usage: preflight.sh <agent|fim>
# Exit: 0 ok | 10 GPU/VRAM | 11 network/conflicting service | 12 schema | 14 file/env missing
set -euo pipefail
export LC_ALL=C
umask 022

readonly EXIT_GPU=10
readonly EXIT_NET=11
readonly EXIT_SCHEMA=12
readonly EXIT_FILE=14

config_dir="${LOCAL_AI_CONFIG_DIR:-/etc/local-ai}"
models_dir="${LOCAL_AI_MODELS_DIR:-/var/lib/local-ai/models}"
[[ "$config_dir" != "/" ]] && config_dir="${config_dir%/}"
[[ "$models_dir" != "/" ]] && models_dir="${models_dir%/}"
nvidia_smi="${LOCAL_AI_NVIDIA_SMI:-/usr/lib/wsl/lib/nvidia-smi}"
dxg_path="${LOCAL_AI_DXG_PATH:-/dev/dxg}"

die() {
	local code="$1"
	shift
	printf 'preflight: %s\n' "$*" >&2
	exit "$code"
}

if [[ $# -ne 1 ]]; then
	die "$EXIT_SCHEMA" "usage: preflight.sh <agent|fim>"
fi
role="$1"
if [[ "$role" != "agent" && "$role" != "fim" ]]; then
	die "$EXIT_SCHEMA" "role: must be agent or fim"
fi

env_file="${config_dir}/${role}.env"
if [[ ! -f "$env_file" || ! -r "$env_file" ]]; then
	die "$EXIT_FILE" "env file missing or unreadable: ${env_file}"
fi

# --- 14(env) done; 12: strict parse, never source ---
if LC_ALL=C grep -q $'\r' -- "$env_file"; then
	die "$EXIT_SCHEMA" "${env_file}: contains CR byte"
fi
if [[ "$(wc -c < "$env_file")" -ne "$(tr -d '\0' < "$env_file" | wc -c)" ]]; then
	die "$EXIT_SCHEMA" "${env_file}: contains NUL byte"
fi
env_content="$(cat -- "$env_file" && printf x)"
env_content="${env_content%x}"

declare -A cfg=()
readonly -a required_keys=(
	LOCAL_AI_ROLE LOCAL_AI_HOST LOCAL_AI_PORT LOCAL_AI_MODEL_PATH LOCAL_AI_ALIAS
	LOCAL_AI_CTX_SIZE LOCAL_AI_PARALLEL LOCAL_AI_BATCH_SIZE LOCAL_AI_UBATCH_SIZE
	LOCAL_AI_CACHE_TYPE_K LOCAL_AI_CACHE_TYPE_V LOCAL_AI_CACHE_RAM_MIB
	LOCAL_AI_LOAD_MODE LOCAL_AI_MIN_FREE_VRAM_MIB LOCAL_AI_API_KEY_FILE
	LOCAL_AI_CORS_ORIGINS
)

lineno=0
while IFS= read -r line || [[ -n "$line" ]]; do
	lineno=$((lineno + 1))
	if [[ -z "$line" || "$line" == \#* ]]; then
		continue
	fi
	if [[ ! "$line" =~ ^(LOCAL_AI_[A-Z_]+)=([^[:space:]]*)$ ]]; then
		die "$EXIT_SCHEMA" "${env_file}:${lineno}: not a strict KEY=VALUE line"
	fi
	key="${BASH_REMATCH[1]}"
	if [[ -n "${cfg[$key]+set}" ]]; then
		die "$EXIT_SCHEMA" "${key}: duplicate"
	fi
	cfg["$key"]="${BASH_REMATCH[2]}"
done <<<"$env_content"

for key in "${required_keys[@]}"; do
	if [[ -z "${cfg[$key]+set}" ]]; then
		die "$EXIT_SCHEMA" "${key}: missing"
	fi
done

# int_in KEY MIN MAX -> prints decimal value or exits 12
int_in() {
	local key="$1" min="$2" max="$3" v="${cfg[$1]}"
	if [[ ! "$v" =~ ^[0-9]{1,9}$ ]]; then
		die "$EXIT_SCHEMA" "${key}: not an integer"
	fi
	v=$((10#$v))
	if ((v < min || v > max)); then
		die "$EXIT_SCHEMA" "${key}: out of range ${min}..${max}"
	fi
	printf '%s' "$v"
}

in_set() {
	local key="$1" v="${cfg[$1]}"
	shift
	local item
	for item in "$@"; do
		[[ "$v" == "$item" ]] && return 0
	done
	die "$EXIT_SCHEMA" "${key}: not in {$*}"
}

if [[ "${cfg[LOCAL_AI_ROLE]}" != "$role" ]]; then
	die "$EXIT_SCHEMA" "LOCAL_AI_ROLE: must equal ${role}"
fi
in_set LOCAL_AI_ROLE agent fim
port="$(int_in LOCAL_AI_PORT 1024 65535)"
if [[ ! "${cfg[LOCAL_AI_ALIAS]}" =~ ^[a-z0-9-]+$ ]]; then
	die "$EXIT_SCHEMA" "LOCAL_AI_ALIAS: must match [a-z0-9-]+"
fi
model_path="${cfg[LOCAL_AI_MODEL_PATH]}"
if [[ "$model_path" != "${models_dir}/"* || "$model_path" == *..* ]]; then
	die "$EXIT_SCHEMA" "LOCAL_AI_MODEL_PATH: must be under ${models_dir}/"
fi
ctx="$(int_in LOCAL_AI_CTX_SIZE 4096 262144)"
if ((ctx % 256 != 0)); then
	die "$EXIT_SCHEMA" "LOCAL_AI_CTX_SIZE: not divisible by 256"
fi
int_in LOCAL_AI_PARALLEL 1 2 >/dev/null
batch="$(int_in LOCAL_AI_BATCH_SIZE 1 999999999)"
ubatch="$(int_in LOCAL_AI_UBATCH_SIZE 1 999999999)"
if ((ubatch > batch)); then
	die "$EXIT_SCHEMA" "LOCAL_AI_UBATCH_SIZE: exceeds LOCAL_AI_BATCH_SIZE"
fi
readonly -a valid_kv_types=(f16 bf16 f8_e4m3 q8_0 q4_0)
in_set LOCAL_AI_CACHE_TYPE_K "${valid_kv_types[@]}"
in_set LOCAL_AI_CACHE_TYPE_V "${valid_kv_types[@]}"
if [[ "${cfg[LOCAL_AI_CACHE_TYPE_K]}" != "${cfg[LOCAL_AI_CACHE_TYPE_V]}" ]]; then
	die "$EXIT_SCHEMA" "LOCAL_AI_CACHE_TYPE_K/V: must be equal"
fi
int_in LOCAL_AI_CACHE_RAM_MIB 0 16384 >/dev/null
in_set LOCAL_AI_LOAD_MODE auto mmap none dio
min_vram="$(int_in LOCAL_AI_MIN_FREE_VRAM_MIB 8500 999999999)"
key_file="${cfg[LOCAL_AI_API_KEY_FILE]}"
if [[ "$key_file" != "${config_dir}/api.key" ]]; then
	die "$EXIT_SCHEMA" "LOCAL_AI_API_KEY_FILE: must equal ${config_dir}/api.key"
fi
if [[ "${cfg[LOCAL_AI_CORS_ORIGINS]}" != "localhost" ]]; then
	die "$EXIT_SCHEMA" "LOCAL_AI_CORS_ORIGINS: must be localhost"
fi

# --- 11: network and conflicting services ---
if [[ "${cfg[LOCAL_AI_HOST]}" != "127.0.0.1" ]]; then
	die "$EXIT_NET" "LOCAL_AI_HOST: must be 127.0.0.1"
fi
if ! ss_out="$(ss -H -tln 2>/dev/null)"; then
	die "$EXIT_NET" "ss -H -tln failed; cannot verify port ${port}"
fi
while read -r _ _ _ local_addr _; do
	if [[ "$local_addr" == *":${port}" ]]; then
		die "$EXIT_NET" "LOCAL_AI_PORT: ${port} already in LISTEN"
	fi
done <<<"$ss_out"
for unit in cloudflared.service snap.ollama.listener.service ssh.socket ssh.service; do
	if systemctl is-active --quiet "$unit" 2>/dev/null; then
		die "$EXIT_NET" "${unit}: active, must be stopped"
	fi
done

# --- 14(files) ---
if [[ ! -f "$model_path" || ! -r "$model_path" ]]; then
	die "$EXIT_FILE" "LOCAL_AI_MODEL_PATH: file missing or unreadable"
fi
if [[ ! -f "$key_file" || ! -r "$key_file" ]]; then
	die "$EXIT_FILE" "LOCAL_AI_API_KEY_FILE: file missing or unreadable"
fi
if LC_ALL=C grep -q $'\r' -- "$key_file" 2>/dev/null ||
   [[ "$(wc -c < "$key_file" 2>/dev/null || echo -1)" -ne "$(tr -d '\0' < "$key_file" 2>/dev/null | wc -c)" ]]; then
	die "$EXIT_FILE" "LOCAL_AI_API_KEY_FILE: invalid control or NUL byte"
fi
if ! (
	key_val="$(cat -- "$key_file" 2>/dev/null)" || exit 1
	[[ "$key_val" != *$'\n'* && "$key_val" != \#* && "$key_val" =~ ^[!-~]{32,}$ ]]
); then
	die "$EXIT_FILE" "LOCAL_AI_API_KEY_FILE: must be a single printable non-comment token of >= 32 characters"
fi

# --- 10: GPU ---
if [[ ! -r "$dxg_path" || ! -w "$dxg_path" ]]; then
	die "$EXIT_GPU" "${dxg_path}: not readable and writable"
fi
if ! free_raw="$("$nvidia_smi" --query-gpu=memory.free --format=csv,noheader,nounits 2>/dev/null)"; then
	die "$EXIT_GPU" "nvidia-smi failed"
fi
free_mib="${free_raw%%$'\n'*}"
free_mib="${free_mib//[[:space:]]/}"
if [[ ! "$free_mib" =~ ^[0-9]{1,9}$ ]]; then
	die "$EXIT_GPU" "nvidia-smi: non-numeric memory.free"
fi
free_mib=$((10#$free_mib))
if ((free_mib < min_vram)); then
	die "$EXIT_GPU" "free VRAM ${free_mib} MiB < LOCAL_AI_MIN_FREE_VRAM_MIB ${min_vram}"
fi

printf 'preflight OK: role=%s port=%s free_vram_mib=%s\n' "$role" "$port" "$free_mib"
