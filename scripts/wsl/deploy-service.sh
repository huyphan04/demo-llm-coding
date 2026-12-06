#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C
umask 022

readonly SERVICE_USER="local-ai"
readonly MIN_KEY_CHARS=32

pending_tmp=()

err() {
	printf 'ERROR: %s\n' "$*" >&2
}

cleanup() {
	local f
	for f in ${pending_tmp[@]+"${pending_tmp[@]}"}; do
		rm -f -- "$f"
	done
}
trap cleanup EXIT

die() {
	local code="$1"
	shift
	err "$@"
	exit "$code"
}

usage() {
	printf 'Usage: %s --role <agent|fim> --profile <path>\n' "${0##*/}" >&2
	exit 12
}

role=""
profile=""
while (($# > 0)); do
	case "$1" in
	--role)
		(($# >= 2)) || usage
		role="$2"
		shift 2
		;;
	--profile)
		(($# >= 2)) || usage
		profile="$2"
		shift 2
		;;
	*) usage ;;
	esac
done
[[ "$role" == "agent" || "$role" == "fim" ]] || usage
[[ -n "$profile" ]] || usage

is_root=0
if [[ "$(id -u)" -eq 0 ]]; then
	is_root=1
fi

deploy_root=""
tmp_mode=0
systemctl_bin="systemctl"
if [[ "${LOCAL_AI_ALLOW_NONROOT_TMP:-}" == "1" && -n "${LOCAL_AI_DEPLOY_ROOT:-}" ]]; then
	real_tmp="$(realpath /tmp)"
	real_deploy="$(realpath -m -- "$LOCAL_AI_DEPLOY_ROOT")"
	if [[ "$real_deploy" == "$real_tmp" || "$real_deploy" != "${real_tmp}/"* ]]; then
		die 14 "LOCAL_AI_DEPLOY_ROOT must resolve strictly under /tmp/"
	fi
	deploy_root="$real_deploy"
	tmp_mode=1
	systemctl_bin="${LOCAL_AI_SYSTEMCTL_BIN:-systemctl}"
elif [[ "$is_root" -ne 1 ]]; then
	die 14 "root is required"
fi

readonly CONFIG_DIR="${deploy_root}/etc/local-ai"
readonly KEY_FILE="${CONFIG_DIR}/api.key"
readonly OPT_DIR="${deploy_root}/opt/local-ai"
readonly SCRIPTS_DIR="${OPT_DIR}/scripts"
readonly VAR_LIB_DIR="${deploy_root}/var/lib/local-ai"
readonly MODELS_DIR="${VAR_LIB_DIR}/models"
readonly UNIT_DST="${deploy_root}/etc/systemd/system/local-ai@.service"

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
repo_root="$(cd -- "$script_dir/../.." && pwd)"
preflight_src="$repo_root/scripts/wsl/preflight.sh"
unit_src="$repo_root/systemd/local-ai@.service"

reject_cr() {
	local path="$1"
	if LC_ALL=C grep -q $'\r' -- "$path"; then
		die 12 "'$path' contains carriage return (CR) bytes"
	fi
}

# Validate every input before mutating the system.
for g in video render; do
	getent group "$g" >/dev/null || die 14 "required group '$g' does not exist"
done
[[ -f "$preflight_src" ]] || die 14 "missing preflight script: $preflight_src"
[[ -f "$profile" ]] || die 14 "missing profile: $profile"
[[ -f "$unit_src" ]] || die 14 "missing unit file: $unit_src"
reject_cr "$preflight_src"
reject_cr "$profile"
reject_cr "$unit_src"

profile_role="$(sed -n 's/^LOCAL_AI_ROLE=//p' -- "$profile" | tail -n 1)"
[[ "$profile_role" == "$role" ]] || die 12 "profile LOCAL_AI_ROLE '$profile_role' does not match --role '$role'"

# install_atomic <src> <dst> <mode> <owner> <group>: temp file in dst dir, then rename.
install_atomic() {
	local src="$1" dst="$2" mode="$3" owner="$4" group="$5" tmp
	mkdir -p -- "$(dirname -- "$dst")"
	tmp="$(mktemp "$(dirname -- "$dst")/.${dst##*/}.XXXXXX")"
	pending_tmp+=("$tmp")
	if [[ "$is_root" -eq 1 && "$tmp_mode" -eq 0 ]]; then
		install -m "$mode" -o "$owner" -g "$group" -- "$src" "$tmp"
	else
		install -m "$mode" -- "$src" "$tmp"
	fi
	mv -Tf -- "$tmp" "$dst"
}

is_valid_key_file() {
	[[ -f "$KEY_FILE" && ! -L "$KEY_FILE" && -r "$KEY_FILE" ]] || return 1
	if LC_ALL=C grep -q $'\r' -- "$KEY_FILE" 2>/dev/null; then
		return 1
	fi
	if [[ "$(wc -c < "$KEY_FILE")" -ne "$(tr -d '\0' < "$KEY_FILE" | wc -c)" ]]; then
		return 1
	fi
	local kv
	kv="$(cat -- "$KEY_FILE" 2>/dev/null)" || return 1
	[[ "$kv" != *$'\n'* && "$kv" != \#* && "$kv" =~ ^[!-~]{32,}$ ]]
}

if [[ "$is_root" -eq 1 && "$tmp_mode" -eq 0 ]] && ! id -u "$SERVICE_USER" >/dev/null 2>&1; then
	useradd --system --no-create-home --shell /usr/sbin/nologin "$SERVICE_USER"
fi

if [[ "$is_root" -eq 1 && "$tmp_mode" -eq 0 ]]; then
	install -d -m 0750 -o root -g "$SERVICE_USER" "$CONFIG_DIR"
	install -d -m 0755 -o root -g root "$VAR_LIB_DIR"
	install -d -m 0755 -o root -g "$SERVICE_USER" "$MODELS_DIR"
else
	install -d -m 0750 "$CONFIG_DIR"
	install -d -m 0755 "$VAR_LIB_DIR" "$MODELS_DIR"
fi

if is_valid_key_file; then
	if [[ "$is_root" -eq 1 && "$tmp_mode" -eq 0 ]]; then
		chown root:"$SERVICE_USER" "$KEY_FILE"
	fi
	chmod 0640 "$KEY_FILE"
else
	key_tmp="$(umask 0027 && mktemp "$CONFIG_DIR/.api.key.XXXXXX")"
	pending_tmp+=("$key_tmp")
	(umask 0027 && head -c 32 /dev/urandom | od -An -tx1 | tr -d ' \n' >"$key_tmp")
	if [[ "$is_root" -eq 1 && "$tmp_mode" -eq 0 ]]; then
		chown root:"$SERVICE_USER" "$key_tmp"
	fi
	chmod 0640 "$key_tmp"
	mv -Tf -- "$key_tmp" "$KEY_FILE"
fi

if [[ "$is_root" -eq 1 && "$tmp_mode" -eq 0 ]]; then
	install -d -m 0755 -o root -g root "$OPT_DIR" "$SCRIPTS_DIR"
else
	install -d -m 0755 "$OPT_DIR" "$SCRIPTS_DIR"
fi
install_atomic "$preflight_src" "$SCRIPTS_DIR/preflight.sh" 0755 root root
install_atomic "$profile" "$CONFIG_DIR/$role.env" 0640 root "$SERVICE_USER"
install_atomic "$unit_src" "$UNIT_DST" 0644 root root

"$systemctl_bin" daemon-reload

printf 'deploy OK role=%s\n' "$role"
