#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C
umask 022

readonly EXIT_OK=0
readonly EXIT_INSUFFICIENT_SPACE=10
readonly EXIT_INVALID_OR_INTEGRITY=12
readonly EXIT_PREREQ_OR_PRIVILEGE=14

pending_tmp=()

cleanup_tmp() {
	local f
	for f in ${pending_tmp[@]+"${pending_tmp[@]}"}; do
		rm -f -- "$f"
	done
}
trap cleanup_tmp EXIT

err() {
	printf 'ERROR: %s\n' "$*" >&2
}

usage() {
	cat <<'EOF' >&2
Usage: fetch-model.sh --manifest <path> --model-id <id> [--activate-role <agent|fim>] [--verify-full]
EOF
}

require_cmd() {
	local cmd="$1"
	if ! command -v "$cmd" >/dev/null 2>&1; then
		err "Required command not found: ${cmd}"
		exit "$EXIT_PREREQ_OR_PRIVILEGE"
	fi
}

parse_manifest_and_env() {
	local manifest_path="$1"
	local model_id="$2"

	python3 - "$manifest_path" "$model_id" <<'PY'
import json
import os
import re
import sys
import urllib.parse
from pathlib import Path

manifest_path = sys.argv[1]
model_id = sys.argv[2]


def fail(msg: str, code: int = 12) -> None:
	print(f"ERROR: {msg}", file=sys.stderr)
	sys.exit(code)


def has_ctrl(s: str) -> bool:
	return any(ord(ch) < 32 or ord(ch) == 127 for ch in s)


def has_ws_or_ctrl(s: str) -> bool:
	return any(ch.isspace() or ord(ch) < 32 or ord(ch) == 127 for ch in s)


def validate_rel_url_part(value: object, field_name: str) -> str:
	if not isinstance(value, str) or not value or has_ws_or_ctrl(value):
		fail(f"Model '{model_id}' field '{field_name}' must be a non-empty string without whitespace or control chars.")
	if "\\" in value or "?" in value or "#" in value:
		fail(f"Model '{model_id}' field '{field_name}' contains disallowed characters.")
	if value.startswith("/") or value.endswith("/"):
		fail(f"Model '{model_id}' field '{field_name}' must not start or end with '/'.")
	parts = value.split("/")
	if "" in parts or "." in parts or ".." in parts:
		fail(f"Model '{model_id}' field '{field_name}' contains invalid path segments.")
	return value


try:
	raw = Path(manifest_path).read_bytes()
except OSError as exc:
	fail(f"Cannot read manifest '{manifest_path}': {exc}", code=14)

if b"\r" in raw:
	fail("Manifest contains carriage return (\\r) bytes (RTD-04).")

if raw.startswith(b"\xef\xbb\xbf"):
	fail("Manifest must not contain a UTF-8 BOM.")

try:
	text = raw.decode("utf-8")
except UnicodeDecodeError as exc:
	fail(f"Manifest is not valid UTF-8: {exc}")

try:
	data = json.loads(text)
except json.JSONDecodeError as exc:
	fail(f"Manifest is not valid JSON: {exc}")

if not isinstance(data, dict):
	fail("Manifest root must be a JSON object.")

schema_version = data.get("schema_version")
if type(schema_version) is not int or schema_version != 1:
	fail("Manifest schema_version must be integer 1.")

allowed_licenses = data.get("allowed_licenses")
if (
	not isinstance(allowed_licenses, list)
	or not allowed_licenses
	or any(not isinstance(lic, str) or not lic.strip() or has_ctrl(lic) for lic in allowed_licenses)
):
	fail("Manifest allowed_licenses must be a non-empty list of license strings.")

models = data.get("models")
if not isinstance(models, list) or not models:
	fail("Manifest models must be a non-empty JSON array.")

seen_ids: set[str] = set()
target = None
for idx, entry in enumerate(models):
	if not isinstance(entry, dict):
		fail(f"Manifest models[{idx}] must be a JSON object.")
	entry_id = entry.get("id")
	if not isinstance(entry_id, str) or not entry_id or has_ws_or_ctrl(entry_id):
		fail(f"Manifest models[{idx}].id must be a non-empty identifier without whitespace.")
	if entry_id in seen_ids:
		fail(f"Duplicate model id in manifest: '{entry_id}'.")
	seen_ids.add(entry_id)
	if entry_id == model_id:
		target = entry

if target is None:
	fail(f"Model id '{model_id}' not found in manifest '{manifest_path}'.")

model_role = target.get("role")
if model_role not in ("agent", "fim"):
	fail(f"Model '{model_id}' role must be 'agent' or 'fim', got {model_role!r}.")

model_license = target.get("license")
if not isinstance(model_license, str) or model_license not in allowed_licenses:
	fail(
		f"Model '{model_id}' license {model_license!r} is not permitted by allowed_licenses {allowed_licenses!r}."
	)

size_bytes = target.get("size_bytes")
if type(size_bytes) is not int or size_bytes <= 0:
	fail(f"Model '{model_id}' size_bytes must be a positive integer.")

sha256 = target.get("sha256")
if not isinstance(sha256, str) or not re.fullmatch(r"[0-9a-f]{64}", sha256):
	fail(f"Model '{model_id}' sha256 must be 64 lowercase hex chars.")

filename = target.get("filename")
if (
	not isinstance(filename, str)
	or not filename
	or filename in (".", "..")
	or ".." in filename
	or "/" in filename
	or "\\" in filename
	or has_ctrl(filename)
	or filename.strip() != filename
):
	fail(f"Model '{model_id}' filename must be a safe basename.")

hf_repo = validate_rel_url_part(target.get("hf_repo"), "hf_repo")
hf_revision = validate_rel_url_part(target.get("hf_revision"), "hf_revision")
download_path = validate_rel_url_part(target.get("download_path"), "download_path")

headroom_raw = os.environ.get("LOCAL_AI_DISK_HEADROOM_BYTES")
if headroom_raw is None or headroom_raw == "":
	headroom_raw = "10737418240"
if not re.fullmatch(r"[0-9]+", headroom_raw):
	fail(f"LOCAL_AI_DISK_HEADROOM_BYTES must be a non-negative integer, got {headroom_raw!r}.")

models_dir_raw = os.environ.get("LOCAL_AI_MODELS_DIR")
if models_dir_raw is None or models_dir_raw == "":
	models_dir_raw = "/var/lib/local-ai/models"
if has_ctrl(models_dir_raw):
	fail("LOCAL_AI_MODELS_DIR contains control characters.")
if not models_dir_raw.startswith("/"):
	fail(f"LOCAL_AI_MODELS_DIR must be an absolute POSIX path, got {models_dir_raw!r}.")
models_dir = os.path.normpath(models_dir_raw)
real_tmp = os.path.realpath("/tmp")
real_models_dir = os.path.realpath(models_dir_raw)
if models_dir == "/" or not models_dir.startswith("/") or real_models_dir == "/":
	fail(f"LOCAL_AI_MODELS_DIR must not resolve to '/': {models_dir_raw!r}.")
tmp_confined = "1" if (real_models_dir != real_tmp and real_models_dir.startswith(real_tmp + "/")) else "0"

hf_base_raw = os.environ.get("LOCAL_AI_HF_BASE_URL")
if hf_base_raw is None or hf_base_raw == "":
	hf_base_raw = "https://huggingface.co"
if has_ws_or_ctrl(hf_base_raw):
	fail("LOCAL_AI_HF_BASE_URL must not contain whitespace or control characters.")
parsed_base = urllib.parse.urlparse(hf_base_raw)
if parsed_base.params or parsed_base.query or parsed_base.fragment:
	fail("LOCAL_AI_HF_BASE_URL must not contain query parameters or fragments.")
if parsed_base.scheme == "https":
	if not parsed_base.netloc:
		fail("LOCAL_AI_HF_BASE_URL https:// URL is missing host.")
	base_clean = hf_base_raw.rstrip("/")
	url_mode = "https"
	download_url = f"{base_clean}/{hf_repo}/resolve/{hf_revision}/{download_path}?download=true"
elif parsed_base.scheme == "file":
	if parsed_base.netloc not in ("", "localhost") or not parsed_base.path.startswith("/"):
		fail("LOCAL_AI_HF_BASE_URL file:// URL must specify an absolute path.")
	base_path = parsed_base.path.rstrip("/")
	url_mode = "file"
	download_url = f"file://{parsed_base.netloc}{base_path}/{hf_repo}/resolve/{hf_revision}/{download_path}"
else:
	fail("LOCAL_AI_HF_BASE_URL must use https:// or file://.")

for line in (
	filename,
	str(size_bytes),
	sha256,
	models_dir,
	headroom_raw,
	url_mode,
	download_url,
	tmp_confined,
	model_role,
):
	print(line)
PY
}

write_sidecar() {
	local final_file="$1"
	local sidecar_file="$2"
	local expected_sha="$3"
	local expected_size="$4"
	local is_root="$5"

	if [[ -L "$final_file" || ! -f "$final_file" ]]; then
		err "Verified model '${final_file}' is not a regular file."
		exit "$EXIT_INVALID_OR_INTEGRITY"
	fi
	if [[ -L "$sidecar_file" || ( -e "$sidecar_file" && ! -f "$sidecar_file" ) ]]; then
		err "Sidecar path '${sidecar_file}' exists and is not a regular file."
		exit "$EXIT_INVALID_OR_INTEGRITY"
	fi

	local stat_out cur_inode cur_mtime cur_size
	if ! stat_out="$(stat -c '%i %Y %s' -- "$final_file" 2>/dev/null)"; then
		err "Failed to stat verified model '${final_file}'."
		exit "$EXIT_INVALID_OR_INTEGRITY"
	fi
	read -r cur_inode cur_mtime cur_size <<< "$stat_out"
	if [[ "$cur_size" != "$expected_size" ]]; then
		err "Verified model '${final_file}' size mismatch (${cur_size} != ${expected_size})."
		exit "$EXIT_INVALID_OR_INTEGRITY"
	fi

	local sidecar_dir tmp_sidecar content
	sidecar_dir="$(dirname -- "$sidecar_file")"
	if ! tmp_sidecar="$(mktemp "${sidecar_dir}/.${sidecar_file##*/}.tmp.XXXXXX" 2>/dev/null)"; then
		err "Failed to create temporary sidecar in '${sidecar_dir}'."
		exit "$EXIT_PREREQ_OR_PRIVILEGE"
	fi
	pending_tmp+=("$tmp_sidecar")
	content="sha256=${expected_sha}"$'\n'"size_bytes=${cur_size}"$'\n'"inode=${cur_inode}"$'\n'"mtime=${cur_mtime}"$'\n'
	if ! printf '%s' "$content" > "$tmp_sidecar"; then
		rm -f -- "$tmp_sidecar"
		err "Failed to write sidecar '${sidecar_file}'."
		exit "$EXIT_PREREQ_OR_PRIVILEGE"
	fi
	if ! chmod 0644 -- "$tmp_sidecar"; then
		rm -f -- "$tmp_sidecar"
		err "Failed to chmod sidecar '${sidecar_file}'."
		exit "$EXIT_PREREQ_OR_PRIVILEGE"
	fi
	if [[ "$is_root" -eq 1 ]]; then
		if ! chown root:root -- "$tmp_sidecar"; then
			rm -f -- "$tmp_sidecar"
			err "Failed to chown sidecar '${sidecar_file}'."
			exit "$EXIT_PREREQ_OR_PRIVILEGE"
		fi
	fi
	if ! mv -Tf -- "$tmp_sidecar" "$sidecar_file"; then
		rm -f -- "$tmp_sidecar"
		err "Failed to atomically move sidecar '${sidecar_file}'."
		exit "$EXIT_PREREQ_OR_PRIVILEGE"
	fi
}

activate_role_symlink() {
	local models_dir="$1"
	local final_file="$2"
	local role="$3"
	local link_path="${models_dir}/active-${role}.gguf"

	if [[ -e "$link_path" && ! -L "$link_path" ]]; then
		err "Cannot activate role '${role}': '${link_path}' exists and is not a symlink."
		exit "$EXIT_INVALID_OR_INTEGRITY"
	fi

	if [[ -L "$link_path" ]]; then
		local current_target resolved_link resolved_final
		current_target="$(readlink -- "$link_path" 2>/dev/null || true)"
		if [[ "$current_target" == "$final_file" ]]; then
			return 0
		fi
		resolved_link="$(readlink -f -- "$link_path" 2>/dev/null || true)"
		resolved_final="$(readlink -f -- "$final_file" 2>/dev/null || true)"
		if [[ -n "$resolved_link" && "$resolved_link" == "$resolved_final" ]]; then
			return 0
		fi
	fi

	local tmp_link
	tmp_link="$(mktemp -u "${models_dir}/.active-${role}.gguf.tmp.XXXXXX")"
	pending_tmp+=("$tmp_link")
	if ! ln -s -- "$final_file" "$tmp_link"; then
		err "Failed to create temporary symlink for '${link_path}'."
		exit "$EXIT_PREREQ_OR_PRIVILEGE"
	fi
	if ! mv -Tf -- "$tmp_link" "$link_path"; then
		rm -f -- "$tmp_link"
		err "Failed to atomically update symlink '${link_path}'."
		exit "$EXIT_PREREQ_OR_PRIVILEGE"
	fi
}

check_sidecar_matches() {
	local sidecar_file="$1"
	local expected_sha="$2"
	local cur_size="$3"
	local cur_inode="$4"
	local cur_mtime="$5"
	local is_root="$6"

	if [[ -L "$sidecar_file" || ! -f "$sidecar_file" || ! -r "$sidecar_file" ]]; then
		return 1
	fi

	if [[ "$is_root" -eq 1 ]]; then
		local owner_uid
		owner_uid="$(stat -c '%u' -- "$sidecar_file" 2>/dev/null || echo -1)"
		if [[ "$owner_uid" != "0" ]]; then
			return 1
		fi
	fi

	local expected_content actual_content
	expected_content="sha256=${expected_sha}"$'\n'"size_bytes=${cur_size}"$'\n'"inode=${cur_inode}"$'\n'"mtime=${cur_mtime}"$'\n'
	actual_content="$(cat -- "$sidecar_file" 2>/dev/null && printf 'x')" || return 1
	[[ "${actual_content%x}" == "$expected_content" ]]
}

verify_existing_model() {
	local models_dir="$1"
	local model_id="$2"
	local filename="$3"
	local expected_size="$4"
	local expected_sha="$5"
	local verify_full="$6"
	local activate_role="$7"
	local is_root="$8"

	local final_file="${models_dir}/${filename}"
	local part_file="${models_dir}/${filename}.part"
	local sidecar_file="${models_dir}/.${filename}.sha256"

	if [[ -L "$final_file" || ! -f "$final_file" ]]; then
		err "Existing model path '${final_file}' is not a regular file; refusing to overwrite."
		exit "$EXIT_INVALID_OR_INTEGRITY"
	fi

	local stat_out cur_inode cur_mtime cur_size
	if ! stat_out="$(stat -c '%i %Y %s' -- "$final_file" 2>/dev/null)"; then
		err "Failed to stat existing model '${final_file}'."
		exit "$EXIT_INVALID_OR_INTEGRITY"
	fi
	read -r cur_inode cur_mtime cur_size <<< "$stat_out"

	if [[ "$cur_size" != "$expected_size" ]]; then
		err "Existing model '${final_file}' size mismatch (${cur_size} != ${expected_size}); refusing to overwrite silently."
		exit "$EXIT_INVALID_OR_INTEGRITY"
	fi

	if [[ -L "$part_file" || -f "$part_file" ]]; then
		rm -f -- "$part_file" 2>/dev/null || true
	fi

	if [[ "$verify_full" -eq 0 ]] && check_sidecar_matches "$sidecar_file" "$expected_sha" "$cur_size" "$cur_inode" "$cur_mtime" "$is_root"; then
		if [[ -n "$activate_role" ]]; then
			activate_role_symlink "$models_dir" "$final_file" "$activate_role"
		fi
		printf 'OK: model %s already verified at %s (fast sidecar)\n' "$model_id" "$final_file"
		return 0
	fi

	local actual_sha
	actual_sha="$(sha256sum -- "$final_file" | awk '{print $1}')"
	if [[ "$actual_sha" != "$expected_sha" ]]; then
		err "Existing model '${final_file}' SHA-256 mismatch (expected ${expected_sha}, got ${actual_sha}); refusing to overwrite."
		exit "$EXIT_INVALID_OR_INTEGRITY"
	fi

	write_sidecar "$final_file" "$sidecar_file" "$expected_sha" "$expected_size" "$is_root"
	if [[ -n "$activate_role" ]]; then
		activate_role_symlink "$models_dir" "$final_file" "$activate_role"
	fi
	printf 'OK: model %s verified at %s (sha256sum)\n' "$model_id" "$final_file"
}

check_disk_space() {
	local models_dir="$1"
	local size_bytes="$2"
	local headroom_bytes="$3"
	local part_file="$4"
	local url_mode="$5"

	local existing_part_bytes=0
	if [[ "$url_mode" == "https" && ! -L "$part_file" && -f "$part_file" ]]; then
		local st_size
		st_size="$(stat -c '%s' -- "$part_file" 2>/dev/null || echo 0)"
		if [[ "$st_size" =~ ^[0-9]+$ ]]; then
			existing_part_bytes="$st_size"
		fi
	fi

	local probe_dir="$models_dir"
	local parent_dir
	while [[ ! -d "$probe_dir" ]]; do
		parent_dir="$(dirname -- "$probe_dir")"
		if [[ "$parent_dir" == "$probe_dir" ]]; then
			break
		fi
		probe_dir="$parent_dir"
	done

	local avail_bytes
	avail_bytes="$(df -PB1 -- "$probe_dir" | awk 'NR==2 {print $4}')"
	if [[ ! "$avail_bytes" =~ ^[0-9]+$ ]]; then
		err "Failed to determine free disk space for '${probe_dir}'."
		exit "$EXIT_INSUFFICIENT_SPACE"
	fi

	if ! python3 - "$probe_dir" "$avail_bytes" "$size_bytes" "$headroom_bytes" "$existing_part_bytes" <<'PY'
import sys

probe_dir = sys.argv[1]
avail = int(sys.argv[2])
size = int(sys.argv[3])
headroom = int(sys.argv[4])
existing_part = int(sys.argv[5])
credit = existing_part if 0 < existing_part < size else 0
required = (size - credit) + headroom

if avail <= required:
	print(
		f"ERROR: Insufficient free disk space on '{probe_dir}': {avail} bytes available, > {required} bytes required (model={size}, partial_credit={credit}, headroom={headroom}).",
		file=sys.stderr,
	)
	sys.exit(1)
PY
	then
		exit "$EXIT_INSUFFICIENT_SPACE"
	fi
}

verify_part_file() {
	local part_file="$1"
	local expected_size="$2"
	local expected_sha="$3"

	if [[ -L "$part_file" || ! -f "$part_file" ]]; then
		err "Downloaded staging file missing or not a regular file: '${part_file}'."
		return 1
	fi

	local actual_size
	actual_size="$(stat -c '%s' -- "$part_file" 2>/dev/null || echo -1)"
	if [[ "$actual_size" != "$expected_size" ]]; then
		err "Model size mismatch for '${part_file}': expected ${expected_size} bytes, got ${actual_size}."
		return 1
	fi

	local actual_sha
	actual_sha="$(sha256sum -- "$part_file" | awk '{print $1}')"
	if [[ "$actual_sha" != "$expected_sha" ]]; then
		err "Model SHA-256 mismatch for '${part_file}': expected ${expected_sha}, got ${actual_sha}."
		return 1
	fi
}

download_to_part() {
	local model_id="$1"
	local part_file="$2"
	local expected_size="$3"
	local expected_sha="$4"
	local url_mode="$5"
	local download_url="$6"

	if [[ -L "$part_file" ]]; then
		rm -f -- "$part_file"
	elif [[ -e "$part_file" && ! -f "$part_file" ]]; then
		err "Staging path '${part_file}' exists and is not a regular file."
		exit "$EXIT_INVALID_OR_INTEGRITY"
	elif [[ -f "$part_file" ]]; then
		local existing_size
		existing_size="$(stat -c '%s' -- "$part_file" 2>/dev/null || echo -1)"
		if [[ ! "$existing_size" =~ ^[0-9]+$ ]]; then
			rm -f -- "$part_file"
			err "Failed to stat staging file '${part_file}'."
			exit "$EXIT_INVALID_OR_INTEGRITY"
		elif [[ "$existing_size" == "$expected_size" ]]; then
			if verify_part_file "$part_file" "$expected_size" "$expected_sha"; then
				return 0
			fi
			rm -f -- "$part_file"
			exit "$EXIT_INVALID_OR_INTEGRITY"
		elif (( existing_size > expected_size )); then
			rm -f -- "$part_file"
			err "Staging file '${part_file}' exceeds expected size (${existing_size} > ${expected_size})."
			exit "$EXIT_INVALID_OR_INTEGRITY"
		elif [[ "$url_mode" == "file" ]]; then
			rm -f -- "$part_file"
		fi
	fi

	if [[ "$url_mode" == "https" ]]; then
		if ! curl --fail --location --proto '=https' --tlsv1.2 --retry 5 -C - -o "$part_file" "$download_url"; then
			if [[ -f "$part_file" && ! -L "$part_file" ]]; then
				local post_size
				post_size="$(stat -c '%s' -- "$part_file" 2>/dev/null || echo -1)"
				if [[ ! "$post_size" =~ ^[0-9]+$ ]] || (( post_size == 0 || post_size >= expected_size )); then
					rm -f -- "$part_file"
				fi
			fi
			err "Failed to download model '${model_id}' from '${download_url}'."
			exit "$EXIT_INVALID_OR_INTEGRITY"
		fi
	elif [[ "$url_mode" == "file" ]]; then
		if ! curl --fail --location --proto '=file' -o "$part_file" "$download_url"; then
			rm -f -- "$part_file"
			err "Failed to fetch model '${model_id}' from '${download_url}'."
			exit "$EXIT_INVALID_OR_INTEGRITY"
		fi
	else
		err "Unsupported URL mode '${url_mode}'."
		exit "$EXIT_INVALID_OR_INTEGRITY"
	fi
}

main() {
	local manifest_path=""
	local manifest_seen=0
	local model_id=""
	local model_id_seen=0
	local activate_role=""
	local activate_role_seen=0
	local verify_full=0

	while [[ $# -gt 0 ]]; do
		case "$1" in
			--manifest)
				if [[ "$manifest_seen" -eq 1 || $# -lt 2 || -z "$2" ]]; then
					err "--manifest requires a single non-empty path argument."
					usage
					exit "$EXIT_INVALID_OR_INTEGRITY"
				fi
				manifest_path="$2"
				manifest_seen=1
				shift 2
				;;
			--model-id)
				if [[ "$model_id_seen" -eq 1 || $# -lt 2 || -z "$2" ]]; then
					err "--model-id requires a single non-empty id argument."
					usage
					exit "$EXIT_INVALID_OR_INTEGRITY"
				fi
				model_id="$2"
				model_id_seen=1
				shift 2
				;;
			--activate-role)
				if [[ "$activate_role_seen" -eq 1 || $# -lt 2 || -z "$2" ]]; then
					err "--activate-role requires a single role ('agent' or 'fim')."
					usage
					exit "$EXIT_INVALID_OR_INTEGRITY"
				fi
				case "$2" in
					agent|fim) activate_role="$2" ;;
					*)
						err "Invalid --activate-role '${2}': must be 'agent' or 'fim'."
						usage
						exit "$EXIT_INVALID_OR_INTEGRITY"
						;;
				esac
				activate_role_seen=1
				shift 2
				;;
			--verify-full)
				if [[ "$verify_full" -eq 1 ]]; then
					err "Duplicate flag: --verify-full."
					usage
					exit "$EXIT_INVALID_OR_INTEGRITY"
				fi
				verify_full=1
				shift
				;;
			*)
				err "Unexpected argument: $1"
				usage
				exit "$EXIT_INVALID_OR_INTEGRITY"
				;;
		esac
	done

	if [[ "$manifest_seen" -ne 1 || "$model_id_seen" -ne 1 ]]; then
		err "Missing required flags: --manifest and --model-id are required."
		usage
		exit "$EXIT_INVALID_OR_INTEGRITY"
	fi

	local cmd
	for cmd in python3 curl sha256sum df stat awk readlink ln mv rm mkdir chmod chown getent mktemp id dirname; do
		require_cmd "$cmd"
	done

	if [[ ! -e "$manifest_path" || ! -f "$manifest_path" || ! -r "$manifest_path" ]]; then
		err "Manifest file missing or unreadable: ${manifest_path}"
		exit "$EXIT_PREREQ_OR_PRIVILEGE"
	fi

	local manifest_output=""
	local parse_rc=0
	manifest_output="$(parse_manifest_and_env "$manifest_path" "$model_id")" || parse_rc=$?
	if [[ "$parse_rc" -ne 0 ]]; then
		exit "$parse_rc"
	fi

	local -a fields
	mapfile -t fields <<< "$manifest_output"
	if [[ "${#fields[@]}" -ne 9 ]]; then
		err "Internal error parsing manifest fields."
		exit "$EXIT_INVALID_OR_INTEGRITY"
	fi

	local filename="${fields[0]}"
	local size_bytes="${fields[1]}"
	local sha256="${fields[2]}"
	local models_dir="${fields[3]}"
	local headroom_bytes="${fields[4]}"
	local url_mode="${fields[5]}"
	local download_url="${fields[6]}"
	local tmp_confined="${fields[7]}"
	local model_role="${fields[8]}"

	if [[ -n "$activate_role" && "$activate_role" != "$model_role" ]]; then
		err "Cannot activate role '${activate_role}' for model '${model_id}' declared with role '${model_role}'."
		exit "$EXIT_INVALID_OR_INTEGRITY"
	fi

	local is_root=0
	if [[ "$(id -u)" -eq 0 ]]; then
		is_root=1
	fi
	if [[ "$is_root" -ne 1 ]]; then
		if [[ "${LOCAL_AI_ALLOW_NONROOT_TMP:-}" != "1" || "$tmp_confined" != "1" ]]; then
			err "Root privileges required unless LOCAL_AI_ALLOW_NONROOT_TMP=1 and LOCAL_AI_MODELS_DIR resolves under /tmp/."
			exit "$EXIT_PREREQ_OR_PRIVILEGE"
		fi
	fi

	if [[ -L "$models_dir" || ( -e "$models_dir" && ! -d "$models_dir" ) ]]; then
		err "Models directory path '${models_dir}' exists and is not a directory."
		exit "$EXIT_INVALID_OR_INTEGRITY"
	fi

	local part_file="${models_dir}/${filename}.part"
	local final_file="${models_dir}/${filename}"
	local sidecar_file="${models_dir}/.${filename}.sha256"

	if [[ -e "$final_file" || -L "$final_file" ]]; then
		verify_existing_model "$models_dir" "$model_id" "$filename" "$size_bytes" "$sha256" "$verify_full" "$activate_role" "$is_root"
		exit "$EXIT_OK"
	fi

	check_disk_space "$models_dir" "$size_bytes" "$headroom_bytes" "$part_file" "$url_mode"

	if ! mkdir -p -- "$models_dir"; then
		err "Failed to create models directory '${models_dir}'."
		exit "$EXIT_PREREQ_OR_PRIVILEGE"
	fi
	chmod 0755 -- "$models_dir"
	if [[ "$is_root" -eq 1 ]]; then
		if getent group local-ai >/dev/null 2>&1; then
			chown root:local-ai -- "$models_dir"
		else
			chown root:root -- "$models_dir"
		fi
	fi

	download_to_part "$model_id" "$part_file" "$size_bytes" "$sha256" "$url_mode" "$download_url"

	if ! verify_part_file "$part_file" "$size_bytes" "$sha256"; then
		rm -f -- "$part_file"
		exit "$EXIT_INVALID_OR_INTEGRITY"
	fi

	chmod 0644 -- "$part_file"
	if [[ "$is_root" -eq 1 ]]; then
		chown root:root -- "$part_file"
	fi
	mv -f -- "$part_file" "$final_file"

	write_sidecar "$final_file" "$sidecar_file" "$sha256" "$size_bytes" "$is_root"

	if [[ -n "$activate_role" ]]; then
		activate_role_symlink "$models_dir" "$final_file" "$activate_role"
		printf 'INSTALLED: model %s verified at %s (%s/active-%s.gguf -> %s)\n' \
			"$model_id" "$final_file" "$models_dir" "$activate_role" "$final_file"
	else
		printf 'INSTALLED: model %s verified at %s\n' "$model_id" "$final_file"
	fi
	exit "$EXIT_OK"
}

main "$@"
