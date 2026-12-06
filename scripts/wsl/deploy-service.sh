#!/usr/bin/env bash
set -euo pipefail
umask 022

readonly SERVICE_USER="local-ai"
readonly CONFIG_DIR="/etc/local-ai"
readonly KEY_FILE="/etc/local-ai/api.key"
readonly OPT_DIR="/opt/local-ai"
readonly SCRIPTS_DIR="/opt/local-ai/scripts"
readonly UNIT_DST="/etc/systemd/system/local-ai@.service"
readonly MIN_KEY_CHARS=32

pending_tmp=()

err() {
	printf 'ERROR: %s\n' "$*" >&2
}

cleanup() {
	local f
	for f in "${pending_tmp[@]}"; do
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
	exit 2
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

if [[ "$(id -u)" -ne 0 ]]; then
	die 14 "root is required"
fi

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
reject_cr "$profile"
reject_cr "$unit_src"

profile_role="$(sed -n 's/^LOCAL_AI_ROLE=//p' "$profile" | tail -n 1)"
profile_role="${profile_role%\"}"
profile_role="${profile_role#\"}"
[[ "$profile_role" == "$role" ]] || die 12 "profile LOCAL_AI_ROLE '$profile_role' does not match --role '$role'"

# install_atomic <src> <dst> <mode> <owner> <group>: temp file in dst dir, then rename.
install_atomic() {
	local src="$1" dst="$2" mode="$3" owner="$4" group="$5" tmp
	tmp="$(mktemp "$(dirname -- "$dst")/.${dst##*/}.XXXXXX")"
	pending_tmp+=("$tmp")
	install -m "$mode" -o "$owner" -g "$group" -- "$src" "$tmp"
	mv -f -- "$tmp" "$dst"
}

key_chars() {
	LC_ALL=C tr -d '\r\n' <"$KEY_FILE" | wc -c
}

if ! id -u "$SERVICE_USER" >/dev/null 2>&1; then
	useradd --system --no-create-home --shell /usr/sbin/nologin "$SERVICE_USER"
fi

install -d -m 0750 -o root -g "$SERVICE_USER" "$CONFIG_DIR"

if [[ -f "$KEY_FILE" && ! -L "$KEY_FILE" ]] && (($(key_chars) >= MIN_KEY_CHARS)); then
	chown root:"$SERVICE_USER" "$KEY_FILE"
	chmod 0640 "$KEY_FILE"
else
	key_tmp="$(umask 0027 && mktemp "$CONFIG_DIR/.api.key.XXXXXX")"
	pending_tmp+=("$key_tmp")
	(umask 0027 && head -c 32 /dev/urandom | od -An -tx1 | tr -d ' \n' >"$key_tmp")
	chown root:"$SERVICE_USER" "$key_tmp"
	chmod 0640 "$key_tmp"
	mv -f -- "$key_tmp" "$KEY_FILE"
fi

install -d -m 0755 -o root -g root "$OPT_DIR" "$SCRIPTS_DIR"
install_atomic "$preflight_src" "$SCRIPTS_DIR/preflight.sh" 0755 root root
install_atomic "$profile" "$CONFIG_DIR/$role.env" 0640 root "$SERVICE_USER"
install_atomic "$unit_src" "$UNIT_DST" 0644 root root

systemctl daemon-reload

printf 'deploy OK role=%s\n' "$role"
