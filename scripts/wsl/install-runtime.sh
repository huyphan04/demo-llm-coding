#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C
umask 022

tmp_dir=""
staging_dir=""
assemble_dir=""
old_install_dir=""

err() {
	printf 'ERROR: %s\n' "$*" >&2
}

require_cmd() {
	local cmd="$1"
	if ! command -v "$cmd" >/dev/null 2>&1; then
		err "Required command not found: ${cmd}"
		exit 14
	fi
}

cleanup_staging_and_assemble() {
	if [[ -n "$staging_dir" ]]; then
		rm -rf -- "$staging_dir"
	fi
	if [[ -n "$assemble_dir" ]]; then
		rm -rf -- "$assemble_dir"
	fi
	if [[ -n "$old_install_dir" && ( -e "$old_install_dir" || -L "$old_install_dir" ) ]]; then
		rm -rf -- "$old_install_dir"
	fi
}

cleanup_all() {
	cleanup_staging_and_assemble
	if [[ -n "$tmp_dir" ]]; then
		rm -rf -- "$tmp_dir"
	fi
}

fail_integrity() {
	err "$@"
	cleanup_all
	exit 12
}

parse_manifest() {
	local manifest_path="$1"
	python3 - "$manifest_path" <<'PY'
import json
import os
import re
import sys
import urllib.parse
from pathlib import Path

manifest_path = sys.argv[1]


def fail(msg: str, code: int = 12) -> None:
	print(f"ERROR: {msg}", file=sys.stderr)
	sys.exit(code)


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

release_tag = data.get("release_tag")
if (
	not isinstance(release_tag, str)
	or not re.fullmatch(r"[A-Za-z0-9._+-]+", release_tag)
	or release_tag in (".", "..")
):
	fail("Manifest release_tag must be a non-empty safe identifier.")


def validate_abs_path(value: object, field_name: str) -> str:
	if not isinstance(value, str) or not value.startswith("/"):
		fail(f"Manifest {field_name} must be an absolute POSIX path.")
	if any(ord(ch) < 32 or ord(ch) == 127 for ch in value):
		fail(f"Manifest {field_name} contains control characters.")
	parts = value.split("/")
	if "." in parts or ".." in parts:
		fail(f"Manifest {field_name} must not contain '.' or '..' segments.")
	normalized = os.path.normpath(value)
	if normalized == "/" or not normalized.startswith("/"):
		fail(f"Manifest {field_name} must not be '/'.")
	return normalized


install_dir = validate_abs_path(data.get("install_dir"), "install_dir")
current_symlink = validate_abs_path(data.get("current_symlink"), "current_symlink")
if install_dir == current_symlink:
	fail("Manifest install_dir and current_symlink must be distinct paths.")

real_tmp = os.path.realpath("/tmp")
real_install = os.path.realpath(install_dir)
real_symlink_parent = os.path.realpath(os.path.dirname(current_symlink))
tmp_confined = (
	"1"
	if (
		real_install != real_tmp
		and real_install.startswith(real_tmp + "/")
		and (real_symlink_parent == real_tmp or real_symlink_parent.startswith(real_tmp + "/"))
	)
	else "0"
)

artifacts = data.get("artifacts")
if not isinstance(artifacts, dict):
	fail("Manifest artifacts must be a JSON object.")

allow_file_url = os.environ.get("LOCAL_AI_ALLOW_FILE_URL", "") == "1"


def validate_artifact(key: str) -> tuple[str, str, str, str]:
	entry = artifacts.get(key)
	if not isinstance(entry, dict):
		fail(f"Manifest artifacts.{key} must be a JSON object.")

	filename = entry.get("filename")
	if (
		not isinstance(filename, str)
		or not filename
		or filename in (".", "..")
		or "/" in filename
		or "\\" in filename
		or any(ord(ch) < 32 or ord(ch) == 127 for ch in filename)
	):
		fail(f"Manifest artifacts.{key}.filename must be a valid basename.")

	size_bytes = entry.get("size_bytes")
	if type(size_bytes) is not int or size_bytes <= 0:
		fail(f"Manifest artifacts.{key}.size_bytes must be a positive integer.")

	sha256 = entry.get("sha256")
	if not isinstance(sha256, str) or not re.fullmatch(r"[0-9a-f]{64}", sha256):
		fail(f"Manifest artifacts.{key}.sha256 must be 64 lowercase hex chars.")

	url = entry.get("url")
	if (
		not isinstance(url, str)
		or not url
		or any(ch.isspace() or ord(ch) < 32 or ord(ch) == 127 for ch in url)
	):
		fail(f"Manifest artifacts.{key}.url must be a non-empty URL without whitespace.")

	parsed = urllib.parse.urlparse(url)
	if parsed.scheme == "https":
		if not parsed.netloc:
			fail(f"Manifest artifacts.{key}.url https URL is missing host.")
	elif parsed.scheme == "file":
		if not allow_file_url:
			fail(f"Manifest artifacts.{key}.url file:// requires LOCAL_AI_ALLOW_FILE_URL=1.")
		if parsed.netloc not in ("", "localhost") or not parsed.path.startswith("/"):
			fail(f"Manifest artifacts.{key}.url file:// must specify an absolute path.")
	else:
		fail(f"Manifest artifacts.{key}.url must use https:// (or file:// with LOCAL_AI_ALLOW_FILE_URL=1).")

	return filename, str(size_bytes), sha256, url


rt = validate_artifact("runtime")
cu = validate_artifact("cudart")
if rt[0] == cu[0]:
	fail("Manifest artifacts.runtime.filename and artifacts.cudart.filename must differ.")

for line in (release_tag, install_dir, current_symlink, tmp_confined, *rt, *cu):
	print(line)
PY
}

is_already_installed() {
	local install_dir="$1"
	local current_symlink="$2"
	local expected_marker="$3"
	local marker_file="${install_dir}/.verified.sha256"

	if [[ ! -d "$install_dir" || -L "$install_dir" || ! -L "$current_symlink" ]]; then
		return 1
	fi

	local bin_name
	for bin_name in llama-server llama-bench llama-cli; do
		if [[ ! -f "${install_dir}/${bin_name}" || ! -x "${install_dir}/${bin_name}" ]]; then
			return 1
		fi
	done

	local resolved_current resolved_install
	resolved_current="$(readlink -f -- "$current_symlink" 2>/dev/null || true)"
	resolved_install="$(readlink -f -- "$install_dir" 2>/dev/null || true)"
	if [[ -z "$resolved_current" || "$resolved_current" != "$resolved_install" ]]; then
		return 1
	fi

	if [[ ! -f "$marker_file" || ! -r "$marker_file" ]]; then
		return 1
	fi

	local actual_marker
	actual_marker="$(cat -- "$marker_file" 2>/dev/null; printf 'x')"
	[[ "${actual_marker%x}" == "$expected_marker" ]]
}

check_disk_space() {
	local install_dir="$1"
	local min_free_mib="${LOCAL_AI_MIN_FREE_MIB:-3072}"
	if [[ ! "$min_free_mib" =~ ^[0-9]+$ ]]; then
		err "LOCAL_AI_MIN_FREE_MIB must be a non-negative integer, got '${min_free_mib}'."
		exit 12
	fi

	local probe_dir="$install_dir"
	local parent_dir
	while [[ ! -d "$probe_dir" ]]; do
		parent_dir="$(dirname -- "$probe_dir")"
		if [[ "$parent_dir" == "$probe_dir" ]]; then
			break
		fi
		probe_dir="$parent_dir"
	done

	local avail_mib
	avail_mib="$(df -Pm -- "$probe_dir" | awk 'NR==2 {print $4}')"
	if [[ ! "$avail_mib" =~ ^[0-9]+$ ]]; then
		err "Failed to determine free disk space for '${probe_dir}'."
		exit 10
	fi

	if (( avail_mib < min_free_mib )); then
		err "Insufficient free disk space on '${probe_dir}': ${avail_mib} MiB available, ${min_free_mib} MiB required."
		exit 10
	fi
}

verify_archive() {
	local label="$1"
	local archive_path="$2"
	local expected_size="$3"
	local expected_sha="$4"

	if [[ ! -f "$archive_path" ]]; then
		err "Downloaded ${label} archive missing at '${archive_path}'."
		return 1
	fi

	local actual_size
	actual_size="$(stat -c %s -- "$archive_path" 2>/dev/null || echo -1)"
	if [[ "$actual_size" != "$expected_size" ]]; then
		err "${label} size mismatch: expected ${expected_size} bytes, got ${actual_size}."
		return 1
	fi

	local actual_sha
	actual_sha="$(sha256sum -- "$archive_path" | awk '{print $1}')"
	if [[ "$actual_sha" != "$expected_sha" ]]; then
		err "${label} SHA-256 mismatch: expected ${expected_sha}, got ${actual_sha}."
		return 1
	fi
}

download_archive() {
	local label="$1"
	local dest="$2"
	local expected_size="$3"
	local expected_sha="$4"
	local url="$5"

	if [[ -L "$dest" ]]; then
		rm -f -- "$dest"
	elif [[ -e "$dest" && ! -f "$dest" ]]; then
		fail_integrity "Staging archive path '${dest}' exists and is not a regular file."
	elif [[ -f "$dest" ]]; then
		local existing_size
		existing_size="$(stat -c %s -- "$dest" 2>/dev/null || echo -1)"
		if [[ ! "$existing_size" =~ ^[0-9]+$ ]]; then
			fail_integrity "Cannot stat staged ${label} archive '${dest}'."
		fi
		if [[ "$existing_size" == "$expected_size" ]]; then
			if verify_archive "$label" "$dest" "$expected_size" "$expected_sha" 2>/dev/null; then
				return 0
			fi
			fail_integrity "Pre-staged ${label} archive '${dest}' failed SHA-256 verification."
		fi
		if (( existing_size > expected_size )); then
			fail_integrity "Pre-staged ${label} archive '${dest}' exceeds expected size (${existing_size} > ${expected_size})."
		fi
		if [[ "$url" == file://* ]]; then
			rm -f -- "$dest"
		fi
	fi

	if [[ "$url" == https://* ]]; then
		if ! curl --fail --location --proto '=https' --tlsv1.2 --retry 5 -C - -o "$dest" "$url"; then
			err "Failed to download ${label} from '${url}'."
			exit 12
		fi
	elif [[ "$url" == file://* ]]; then
		if [[ "${LOCAL_AI_ALLOW_FILE_URL:-}" != "1" ]]; then
			fail_integrity "file:// URL is disallowed without LOCAL_AI_ALLOW_FILE_URL=1."
		fi
		if ! curl --fail --location --proto '=file' -o "$dest" "$url"; then
			fail_integrity "Failed to copy ${label} from '${url}'."
		fi
	else
		fail_integrity "Unsupported URL scheme for ${label}: '${url}'."
	fi
}

extract_archive() {
	local label="$1"
	local archive_path="$2"
	local dest_dir="$3"
	if ! tar -xzf "$archive_path" -C "$dest_dir"; then
		fail_integrity "Failed to extract ${label} archive '${archive_path}'."
	fi
}

stage_and_check_ldd() {
	local is_root="$1"
	local bin_name
	local -a matches

	for bin_name in llama-server llama-bench llama-cli; do
		mapfile -d '' -t matches < <(find "${staging_dir}/runtime" "${staging_dir}/cudart" \( -type f -o -type l \) -name "$bin_name" -print0)
		if [[ "${#matches[@]}" -eq 0 ]]; then
			fail_integrity "Required binary '${bin_name}' not found in extracted archives."
		fi
		if ! cp -af -- "${matches[0]}" "${assemble_dir}/${bin_name}"; then
			fail_integrity "Failed to stage binary '${bin_name}'."
		fi
	done

	for bin_name in llama-server llama-bench llama-cli; do
		if [[ ! -f "${assemble_dir}/${bin_name}" ]]; then
			fail_integrity "Staged binary '${bin_name}' is not a valid file."
		fi
	done

	local so_entry
	while IFS= read -r -d '' so_entry; do
		if ! cp -af -- "$so_entry" "${assemble_dir}/"; then
			fail_integrity "Failed to stage shared library '${so_entry}'."
		fi
	done < <(find "$staging_dir" \( -type f -o -type l \) \( -name '*.so' -o -name '*.so.*' \) -print0)

	chmod 0755 -- "$assemble_dir"
	local regular_file
	while IFS= read -r -d '' regular_file; do
		chmod 0755 -- "$regular_file"
	done < <(find "$assemble_dir" -maxdepth 1 -type f -print0)

	if [[ "$is_root" -eq 1 ]]; then
		chown -R root:root -- "$assemble_dir"
	fi

	local ldd_bin="${LOCAL_AI_LDD_BIN:-ldd}"
	local ldd_output=""
	if ! ldd_output="$(LD_LIBRARY_PATH="${assemble_dir}:/usr/lib/wsl/lib" "$ldd_bin" "${assemble_dir}/llama-server" 2>&1)"; then
		printf '%s\n' "$ldd_output" >&2
		fail_integrity "Dynamic library check failed for '${assemble_dir}/llama-server'."
	fi
	if grep -Fq "not found" <<< "$ldd_output"; then
		printf '%s\n' "$ldd_output" >&2
		fail_integrity "Unresolved dynamic library dependencies detected by ldd."
	fi
}

main() {
	local manifest_path=""
	while [[ $# -gt 0 ]]; do
		case "$1" in
			--manifest)
				if [[ $# -lt 2 || -z "$2" || -n "$manifest_path" ]]; then
					err "--manifest requires a single non-empty path argument."
					exit 12
				fi
				manifest_path="$2"
				shift 2
				;;
			*)
				err "Unexpected argument: $1"
				exit 12
				;;
		esac
	done

	if [[ -z "$manifest_path" ]]; then
		err "Usage: install-runtime.sh --manifest <path>"
		exit 12
	fi

	local cmd
	for cmd in python3 curl tar sha256sum df stat awk readlink ln mv rm mkdir chmod chown find cp grep id mktemp; do
		require_cmd "$cmd"
	done

	if [[ ! -e "$manifest_path" || ! -f "$manifest_path" || ! -r "$manifest_path" ]]; then
		err "Manifest file missing or unreadable: ${manifest_path}"
		exit 14
	fi

	local manifest_output=""
	local parse_rc=0
	manifest_output="$(parse_manifest "$manifest_path")" || parse_rc=$?
	if [[ "$parse_rc" -ne 0 ]]; then
		exit "$parse_rc"
	fi

	local -a fields
	mapfile -t fields <<< "$manifest_output"
	if [[ "${#fields[@]}" -ne 12 ]]; then
		err "Internal error parsing manifest fields."
		exit 12
	fi

	local release_tag="${fields[0]}"
	local install_dir="${fields[1]}"
	local current_symlink="${fields[2]}"
	local tmp_confined="${fields[3]}"
	local rt_filename="${fields[4]}"
	local rt_size="${fields[5]}"
	local rt_sha="${fields[6]}"
	local rt_url="${fields[7]}"
	local cu_filename="${fields[8]}"
	local cu_size="${fields[9]}"
	local cu_sha="${fields[10]}"
	local cu_url="${fields[11]}"

	local is_root=0
	if [[ "$(id -u)" -eq 0 ]]; then
		is_root=1
	fi
	if [[ "$is_root" -ne 1 ]]; then
		if [[ "${LOCAL_AI_ALLOW_NONROOT_TMP:-}" != "1" || "$tmp_confined" != "1" ]]; then
			err "Root privileges required to install runtime outside /tmp/."
			exit 14
		fi
	fi

	if [[ -e "$current_symlink" && ! -L "$current_symlink" ]]; then
		err "Current symlink path '${current_symlink}' exists and is not a symlink."
		exit 12
	fi

	local expected_marker
	expected_marker="release_tag=${release_tag}"$'\n'"runtime_sha256=${rt_sha}"$'\n'"cudart_sha256=${cu_sha}"$'\n'

	if is_already_installed "$install_dir" "$current_symlink" "$expected_marker"; then
		printf 'OK: runtime %s already verified at %s (%s -> %s)\n' \
			"$release_tag" "$install_dir" "$current_symlink" "$install_dir"
		exit 0
	fi

	check_disk_space "$install_dir"

	local releases_parent
	releases_parent="$(dirname -- "$install_dir")"
	tmp_dir="${releases_parent}/.tmp-${release_tag}"
	staging_dir="${releases_parent}/.staging-${release_tag}"
	assemble_dir="${releases_parent}/.assemble-${release_tag}"

	trap cleanup_staging_and_assemble EXIT
	cleanup_staging_and_assemble

	mkdir -p -- "$releases_parent" "$tmp_dir" "${staging_dir}/runtime" "${staging_dir}/cudart" "$assemble_dir"

	local rt_archive="${tmp_dir}/${rt_filename}"
	local cu_archive="${tmp_dir}/${cu_filename}"

	download_archive "runtime" "$rt_archive" "$rt_size" "$rt_sha" "$rt_url"
	download_archive "cudart" "$cu_archive" "$cu_size" "$cu_sha" "$cu_url"

	if ! verify_archive "runtime" "$rt_archive" "$rt_size" "$rt_sha" || \
	   ! verify_archive "cudart" "$cu_archive" "$cu_size" "$cu_sha"; then
		cleanup_all
		exit 12
	fi

	extract_archive "runtime" "$rt_archive" "${staging_dir}/runtime"
	extract_archive "cudart" "$cu_archive" "${staging_dir}/cudart"

	stage_and_check_ldd "$is_root"

	printf '%s' "$expected_marker" > "${assemble_dir}/.verified.sha256"
	chmod 0644 -- "${assemble_dir}/.verified.sha256"
	if [[ "$is_root" -eq 1 ]]; then
		chown root:root -- "${assemble_dir}/.verified.sha256"
	fi

	if [[ -e "$install_dir" || -L "$install_dir" ]]; then
		old_install_dir="${releases_parent}/.old-${release_tag}.$$"
		rm -rf -- "$old_install_dir"
		mv -T -- "$install_dir" "$old_install_dir"
	fi
	if ! mv -T -- "$assemble_dir" "$install_dir"; then
		if [[ -n "$old_install_dir" && ( -e "$old_install_dir" || -L "$old_install_dir" ) ]]; then
			mv -T -- "$old_install_dir" "$install_dir" 2>/dev/null || true
			old_install_dir=""
		fi
		fail_integrity "Failed to move assembled runtime into '${install_dir}'."
	fi

	local symlink_parent tmp_link
	symlink_parent="$(dirname -- "$current_symlink")"
	mkdir -p -- "$symlink_parent"
	tmp_link="$(mktemp -u "${symlink_parent}/.current.tmp.XXXXXX")"
	ln -s -- "$install_dir" "$tmp_link"
	if ! mv -Tf -- "$tmp_link" "$current_symlink"; then
		rm -f -- "$tmp_link"
		fail_integrity "Failed to atomically update symlink '${current_symlink}'."
	fi

	if [[ -n "$old_install_dir" && ( -e "$old_install_dir" || -L "$old_install_dir" ) ]]; then
		rm -rf -- "$old_install_dir"
		old_install_dir=""
	fi
	rm -rf -- "$tmp_dir" "$staging_dir"
	printf 'INSTALLED: runtime %s verified at %s (%s -> %s)\n' \
		"$release_tag" "$install_dir" "$current_symlink" "$install_dir"
	exit 0
}

main "$@"
