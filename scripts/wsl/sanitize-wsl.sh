#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C

# Enforce DR-08 WSL2 background service hygiene:
# - Forbidden units: stop + mask snap.ollama.listener.service (falling back to
#   snap stop --disable and systemctl disable when unit file is in /etc/systemd/system);
#   stop + disable cloudflared.service, ssh.socket, ssh.service.
# - Preserved units (read-only status): postgresql@18-main, redis-server.
# - Never touch /var/snap/ollama/common/models/blobs.

readonly EXIT_OK=0
readonly EXIT_POLICY_VIOLATION=11
readonly EXIT_INVALID_ARGS=12
readonly EXIT_PERMISSION_OR_PREREQ=14

readonly FORBIDDEN_UNITS=(
  "snap.ollama.listener.service"
  "cloudflared.service"
  "ssh.socket"
  "ssh.service"
)
readonly PRESERVED_UNITS=(
  "postgresql@18-main"
  "redis-server"
)

SYSTEMCTL_BIN="${LOCAL_AI_SYSTEMCTL_BIN:-systemctl}"
SNAP_BIN="${LOCAL_AI_SNAP_BIN:-snap}"
BACKUP_DIR="${LOCAL_AI_BACKUP_DIR:-/var/backups/local-ai}"
CLOUDFLARED_CONFIG_DIRS="${LOCAL_AI_CLOUDFLARED_CONFIG_DIRS:-/etc/cloudflared:/root/.cloudflared}"
ALLOW_NONROOT_TMP="${LOCAL_AI_ALLOW_NONROOT_TMP:-0}"

usage() {
  cat <<'EOF' >&2
Usage: sanitize-wsl.sh <--check | --apply>

Modes:
  --check   Read-only audit of forbidden and preserved systemd units.
            Exits 0 if clean, 11 if any forbidden unit is active/listening.
  --apply   Idempotently snapshot state (redacting cloudflared secrets) and
            stop/mask/disable forbidden units. Requires root (or test-only
            LOCAL_AI_ALLOW_NONROOT_TMP=1 with LOCAL_AI_BACKUP_DIR=/tmp/...).
EOF
}

PARSED_MODE=""

parse_args() {
  local arg
  for arg in "$@"; do
    case "$arg" in
      --check)
        if [[ -n "$PARSED_MODE" ]]; then
          echo "ERROR: Conflicting or duplicate mode flag '$arg'." >&2
          usage
          exit "$EXIT_INVALID_ARGS"
        fi
        PARSED_MODE="check"
        ;;
      --apply)
        if [[ -n "$PARSED_MODE" ]]; then
          echo "ERROR: Conflicting or duplicate mode flag '$arg'." >&2
          usage
          exit "$EXIT_INVALID_ARGS"
        fi
        PARSED_MODE="apply"
        ;;
      *)
        echo "ERROR: Unknown argument '$arg'." >&2
        usage
        exit "$EXIT_INVALID_ARGS"
        ;;
    esac
  done

  if [[ -z "$PARSED_MODE" ]]; then
    echo "ERROR: Missing required mode flag (--check or --apply)." >&2
    usage
    exit "$EXIT_INVALID_ARGS"
  fi
}

require_cmd() {
  local cmd="$1"
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "ERROR: Required command not found: $cmd" >&2
    exit "$EXIT_PERMISSION_OR_PREREQ"
  fi
}

check_apply_authorization() {
  local uid
  uid="$(id -u)"
  if [[ "$uid" -eq 0 ]]; then
    return 0
  fi

  if [[ "$ALLOW_NONROOT_TMP" == "1" ]] && python3 - "$BACKUP_DIR" <<'PY'
import os
import sys

backup_dir = sys.argv[1]
if not backup_dir.startswith("/tmp/"):
    sys.exit(1)
real_tmp = os.path.realpath("/tmp")
real_target = os.path.realpath(backup_dir)
if not real_target.startswith(real_tmp + "/"):
    sys.exit(1)
PY
  then
    return 0
  fi

  echo "ERROR: --apply requires root privileges (id -u == 0)." >&2
  exit "$EXIT_PERMISSION_OR_PREREQ"
}

trim_single_line() {
  local value="$1"
  value="${value//$'\r'/}"
  value="${value%%$'\n'*}"
  value="${value#"${value%%[![:space:]]*}"}"
  value="${value%"${value##*[![:space:]]}"}"
  printf '%s' "$value"
}

query_systemctl_field() {
  local subcmd="$1"
  local out="" err_file rc=0
  err_file="$(mktemp /tmp/.sanitize-systemctl-err.XXXXXX)"
  set +e
  out="$("$SYSTEMCTL_BIN" "$@" 2>"$err_file")"
  rc=$?
  set -e
  local err_text=""
  err_text="$(cat -- "$err_file" 2>/dev/null || true)"
  rm -f -- "$err_file"

  out="$(trim_single_line "$out")"
  err_text="$(trim_single_line "$err_text")"

  if [[ "$subcmd" == "show" ]]; then
    if [[ "$rc" -ne 0 ]] && ! is_benign_systemctl_error "$err_text"; then
      echo "ERROR: $SYSTEMCTL_BIN $* failed (exit $rc): ${err_text:-unknown error}" >&2
      exit "$EXIT_PERMISSION_OR_PREREQ"
    fi
    if [[ -z "$out" ]]; then
      printf '%s' "unknown"
    else
      printf '%s' "$out"
    fi
    return 0
  fi

  if [[ -n "$out" ]]; then
    printf '%s' "$out"
    return 0
  fi

  if [[ "$rc" -eq 0 ]]; then
    printf '%s' "unknown"
    return 0
  fi

  if is_benign_systemctl_error "$err_text"; then
    if [[ "$subcmd" == "is-enabled" ]]; then
      printf '%s' "not-found"
    else
      printf '%s' "inactive"
    fi
    return 0
  fi

  echo "ERROR: $SYSTEMCTL_BIN $* failed (exit $rc): ${err_text:-empty output}" >&2
  exit "$EXIT_PERMISSION_OR_PREREQ"
}

query_unit_triple() {
  local unit="$1"
  local active sub enabled
  active="$(query_systemctl_field is-active "$unit")" || exit $?
  sub="$(query_systemctl_field show -p SubState --value "$unit")" || exit $?
  sub="${sub#SubState=}"
  if [[ -z "$sub" ]]; then
    sub="unknown"
  fi
  enabled="$(query_systemctl_field is-enabled "$unit")" || exit $?
  printf '%s\t%s\t%s' "$active" "$sub" "$enabled"
}

query_unit_fragment_path() {
  local unit="$1"
  local fragment_path
  fragment_path="$(query_systemctl_field show -p FragmentPath --value "$unit")" || exit $?
  fragment_path="${fragment_path#FragmentPath=}"
  if [[ -z "$fragment_path" ]]; then
    fragment_path="unknown"
  fi
  printf '%s' "$fragment_path"
}

is_forbidden_running() {
  local active="$1"
  local sub="$2"
  case "$active" in
    active|activating|reloading) return 0 ;;
  esac
  case "$sub" in
    running|listening) return 0 ;;
  esac
  return 1
}

unit_target_action() {
  local unit="$1"
  if [[ "$unit" == "snap.ollama.listener.service" ]]; then
    printf '%s' "mask"
  else
    printf '%s' "disable"
  fi
}

AUDIT_VIOLATIONS=0

audit_and_print_summary() {
  AUDIT_VIOLATIONS=0
  local unit triple active sub enabled status

  printf '%-30s  %-10s  %-12s  %-12s  %-12s  %s\n' \
    "UNIT" "POLICY" "ACTIVE" "SUBSTATE" "ENABLED" "STATUS"
  printf '%-30s  %-10s  %-12s  %-12s  %-12s  %s\n' \
    "------------------------------" "----------" "------------" "------------" "------------" "---------"

  for unit in "${FORBIDDEN_UNITS[@]}"; do
    triple="$(query_unit_triple "$unit")" || exit $?
    IFS=$'\t' read -r active sub enabled <<<"$triple"
    if is_forbidden_running "$active" "$sub"; then
      status="VIOLATION"
      AUDIT_VIOLATIONS=$((AUDIT_VIOLATIONS + 1))
    else
      status="OK"
    fi
    printf '%-30s  %-10s  %-12s  %-12s  %-12s  %s\n' \
      "$unit" "forbidden" "$active" "$sub" "$enabled" "$status"
  done

  for unit in "${PRESERVED_UNITS[@]}"; do
    triple="$(query_unit_triple "$unit")" || exit $?
    IFS=$'\t' read -r active sub enabled <<<"$triple"
    printf '%-30s  %-10s  %-12s  %-12s  %-12s  %s\n' \
      "$unit" "preserved" "$active" "$sub" "$enabled" "PRESERVED"
  done
}

capture_baseline_snapshot() {
  local snapshot_file="${BACKUP_DIR}/wsl-services-state.json"

  if ! (umask 0077 && mkdir -p -- "$BACKUP_DIR"); then
    echo "ERROR: Cannot create backup directory: $BACKUP_DIR" >&2
    exit "$EXIT_PERMISSION_OR_PREREQ"
  fi
  chmod 0700 -- "$BACKUP_DIR"
  if [[ "$(id -u)" -eq 0 ]]; then
    chown root:root -- "$BACKUP_DIR"
  fi

  if [[ -s "$snapshot_file" ]]; then
    chmod 0600 "$snapshot_file"
    if [[ "$(id -u)" -eq 0 ]]; then
      chown root:root "$snapshot_file"
    fi
    return 0
  fi

  local units_tsv=""
  local unit triple active sub enabled policy action
  for unit in "${FORBIDDEN_UNITS[@]}"; do
    triple="$(query_unit_triple "$unit")"
    IFS=$'\t' read -r active sub enabled <<<"$triple"
    policy="forbidden"
    action="$(unit_target_action "$unit")"
    units_tsv+="${unit}"$'\t'"${policy}"$'\t'"${action}"$'\t'"${active}"$'\t'"${sub}"$'\t'"${enabled}"$'\n'
  done
  for unit in "${PRESERVED_UNITS[@]}"; do
    triple="$(query_unit_triple "$unit")"
    IFS=$'\t' read -r active sub enabled <<<"$triple"
    units_tsv+="${unit}"$'\t'"preserved"$'\t'"preserve"$'\t'"${active}"$'\t'"${sub}"$'\t'"${enabled}"$'\n'
  done

  local cf_systemd_props=""
  cf_systemd_props="$("$SYSTEMCTL_BIN" show -p ExecStart -p FragmentPath -p DropInPaths -p Environment -p EnvironmentFiles cloudflared.service 2>/dev/null || true)"

  # Pass raw systemd output and unit table via private FDs 3 and 4 so secrets never hit argv or env.
  python3 - "$snapshot_file" "$BACKUP_DIR" "$CLOUDFLARED_CONFIG_DIRS" \
    3<<<"$units_tsv" 4<<<"$cf_systemd_props" <<'PY'
import datetime
import json
import os
import re
import shlex
import sys
import tempfile

snapshot_file = sys.argv[1]
backup_dir = sys.argv[2]
config_dirs_raw = sys.argv[3]

with os.fdopen(3, "r", encoding="utf-8", errors="replace") as f3:
    units_tsv = f3.read()
with os.fdopen(4, "r", encoding="utf-8", errors="replace") as f4:
    systemd_props = f4.read()

units = {}
for line in units_tsv.splitlines():
    if not line.strip():
        continue
    unit, policy, action, active, sub, enabled = line.split("\t")
    units[unit] = {
        "policy": policy,
        "target_action": action,
        "is_active": active,
        "sub_state": sub,
        "is_enabled": enabled,
    }

SENSITIVE_CLI_FLAGS = {
    "--token",
    "-token",
    "--tunnel-token",
    "-tunnel-token",
    "--credentials-file",
    "-credentials-file",
    "--origincert",
    "-origincert",
    "--api-key",
    "-api-key",
    "--secret",
    "-secret",
    "--password",
    "-password",
}

SENSITIVE_KV_KEYS = {
    "token",
    "tunnel-token",
    "tunnel_token",
    "credentials-file",
    "credentials_file",
    "credentials",
    "tunnel-credentials",
    "tunnel_credentials",
    "origincert",
    "origin-cert",
    "origin_cert",
    "secret",
    "client-secret",
    "client_secret",
    "tunnel-secret",
    "tunnel_secret",
    "account-tag",
    "account_tag",
    "api-key",
    "api_key",
    "apikey",
    "api-token",
    "api_token",
    "access-token",
    "access_token",
    "refresh-token",
    "refresh_token",
    "bearer",
    "authorization",
    "password",
    "passwd",
    "private-key",
    "private_key",
}

CREDENTIAL_EXTENSIONS = (".json", ".pem", ".key", ".crt", ".p12", ".pfx")

seen_secrets = set()


def remember_secret(val):
    if val is None:
        return
    s = str(val).strip().strip("\"'")
    if (
        len(s) >= 8
        and s != "[REDACTED]"
        and s.lower() not in ("true", "false", "null", "none", "cloudflared", "localhost")
    ):
        seen_secrets.add(s)


def strip_yaml_comment(text):
    in_single = False
    in_double = False
    for idx, ch in enumerate(text):
        if ch == "'" and not in_double:
            in_single = not in_single
        elif ch == '"' and not in_single:
            in_double = not in_double
        elif ch == "#" and not in_single and not in_double:
            if idx == 0 or text[idx - 1].isspace():
                return text[:idx].rstrip()
    return text.rstrip()


def unquote(val):
    v = val.strip()
    if len(v) >= 2 and ((v[0] == '"' and v[-1] == '"') or (v[0] == "'" and v[-1] == "'")):
        return v[1:-1]
    return v


def redact_secrets_in_text(text):
    if text is None:
        return None
    s = str(text)

    # Strip CLI flag secrets: --token VALUE or --token=VALUE
    flag_pattern = (
        r"(--?(?:tunnel-)?token|--?credentials-file|--?origincert|--?api-key|--?secret|--?password)"
        r"(?:=|\s+)(\"[^\"]*\"|'[^']*'|\S+)"
    )

    def _repl_flag(match):
        remember_secret(match.group(2))
        return f"{match.group(1)} [REDACTED]"

    s = re.sub(flag_pattern, _repl_flag, s, flags=re.IGNORECASE)

    # Strip ENV secrets like TUNNEL_TOKEN=...
    env_pattern = r"\b(TUNNEL_TOKEN|CF_TUNNEL_TOKEN|CLOUDFLARED_TOKEN|API_KEY|API_TOKEN|ACCESS_TOKEN|SECRET|PASSWORD)\s*[:=]\s*(\"[^\"]*\"|'[^']*'|\S+)"

    def _repl_env(match):
        remember_secret(match.group(2))
        return f"{match.group(1)}=[REDACTED]"

    s = re.sub(env_pattern, _repl_env, s, flags=re.IGNORECASE)

    # Strip Bearer / Basic auth headers
    def _repl_auth(match):
        remember_secret(match.group(2))
        return f"{match.group(1)} [REDACTED]"

    s = re.sub(r"\b(Bearer|Basic)\s+([A-Za-z0-9._~+/=-]{6,})", _repl_auth, s, flags=re.IGNORECASE)

    # Strip JWT-like blobs
    def _repl_jwt(match):
        remember_secret(match.group(0))
        return "[REDACTED]"

    s = re.sub(r"\beyJ[A-Za-z0-9_-]{8,}(?:\.[A-Za-z0-9_-]+){1,2}\b", _repl_jwt, s)

    # Strip URL userinfo (scheme://user:pass@host)
    def _repl_userinfo(match):
        remember_secret(match.group(2))
        return f"{match.group(1)}[REDACTED]@"

    s = re.sub(r"([a-zA-Z][a-zA-Z0-9+.-]*://)([^/\s@]+:[^/\s@]+)@", _repl_userinfo, s)

    def _repl_query_secret(match):
        remember_secret(match.group(3))
        return f"{match.group(1)}{match.group(2)}=[REDACTED]"

    s = re.sub(
        r"([?&;#])([A-Za-z0-9_.-]*?(?:token|secret|key|pass|passwd|password|auth|credential|bearer|sig|signature))=([^&#\s\"']+)",
        _repl_query_secret,
        s,
        flags=re.IGNORECASE,
    )

    for sec in sorted(seen_secrets, key=len, reverse=True):
        if sec in s:
            s = s.replace(sec, "[REDACTED]")
    return s


def sanitize_cli_tokens(tokens):
    sanitized = []
    redacted_flags = []
    config_paths = []
    i = 0
    while i < len(tokens):
        tok = tokens[i]
        lower = tok.lower()
        if lower in ("--config", "-config") and i + 1 < len(tokens):
            config_paths.append(tokens[i + 1])
            sanitized.extend([tok, tokens[i + 1]])
            i += 2
            continue
        if lower.startswith("--config=") or lower.startswith("-config="):
            _, cfg_val = tok.split("=", 1)
            config_paths.append(cfg_val)
            sanitized.append(tok)
            i += 1
            continue

        matched_eq = False
        for flag in SENSITIVE_CLI_FLAGS:
            if lower.startswith(flag + "="):
                _, secret_val = tok.split("=", 1)
                remember_secret(secret_val)
                redacted_flags.append(flag)
                sanitized.append(f"{flag}=[REDACTED]")
                matched_eq = True
                break
        if matched_eq:
            i += 1
            continue

        if lower in SENSITIVE_CLI_FLAGS:
            redacted_flags.append(lower)
            sanitized.append(tok)
            if i + 1 < len(tokens):
                remember_secret(tokens[i + 1])
                sanitized.append("[REDACTED]")
                i += 2
            else:
                i += 1
            continue

        sanitized.append(redact_secrets_in_text(tok))
        i += 1

    return " ".join(sanitized), sorted(set(redacted_flags)), config_paths


def split_shell_tokens(cmd_str):
    try:
        return shlex.split(cmd_str)
    except ValueError:
        return cmd_str.split()


exec_commands_raw = []
fragment_paths = []

for prop_line in systemd_props.splitlines():
    if prop_line.startswith("ExecStart="):
        val = prop_line[len("ExecStart="):].strip()
        if not val:
            continue
        argv_matches = re.findall(r"argv\[\]=(.*?)\s*;\s*ignore_errors=", val)
        if argv_matches:
            exec_commands_raw.extend(argv_matches)
        else:
            exec_commands_raw.append(val)
    elif prop_line.startswith("FragmentPath=") or prop_line.startswith("DropInPaths="):
        val = prop_line.split("=", 1)[1].strip()
        for item in val.split():
            if item and os.path.isfile(item):
                fragment_paths.append(item)


def read_unit_file_lines(path):
    try:
        with open(path, "r", encoding="utf-8", errors="replace") as fh:
            raw_lines = fh.readlines()
    except OSError:
        return []
    merged = []
    buf = ""
    for line in raw_lines:
        stripped_nl = line.rstrip("\r\n")
        if stripped_nl.endswith("\\"):
            buf += stripped_nl[:-1] + " "
        else:
            merged.append(buf + stripped_nl)
            buf = ""
    if buf:
        merged.append(buf)
    return merged


redacted_systemd_fields = set()
for unit_path in fragment_paths:
    for uline in read_unit_file_lines(unit_path):
        sline = uline.strip()
        if not sline or sline.startswith("#") or sline.startswith(";"):
            continue
        if sline.startswith("ExecStart="):
            cmd = sline[len("ExecStart="):].strip().lstrip("-@+!:")
            if cmd and cmd not in exec_commands_raw:
                exec_commands_raw.append(cmd)
        elif sline.startswith("Environment=") or sline.startswith("EnvironmentFile="):
            # Capture secret values into seen_secrets so they can never leak, without emitting them.
            if any(k in sline.upper() for k in ("TOKEN", "SECRET", "KEY", "CREDENTIAL", "PASSWORD")):
                redacted_systemd_fields.add(sline.split("=", 1)[0])
                redact_secrets_in_text(sline)

unit_exec_start_sanitized = []
discovered_config_files = []

for cmd_raw in exec_commands_raw:
    tokens = split_shell_tokens(cmd_raw)
    sanitized_cmd, flags, cfgs = sanitize_cli_tokens(tokens)
    if sanitized_cmd:
        unit_exec_start_sanitized.append(sanitized_cmd)
    redacted_systemd_fields.update(flags)
    for cfg in cfgs:
        discovered_config_files.append(cfg)

candidate_files = []
seen_real_paths = set()
credential_files_count = 0


def register_candidate_file(path):
    global credential_files_count
    if not path or not os.path.isfile(path):
        return
    real = os.path.realpath(path)
    if real in seen_real_paths:
        return
    seen_real_paths.add(real)
    lower_name = os.path.basename(real).lower()
    if lower_name.endswith(CREDENTIAL_EXTENSIONS) or "credentials" in lower_name:
        credential_files_count += 1
        return
    try:
        if os.path.getsize(real) > 1048576:
            return
    except OSError:
        return
    candidate_files.append(path)


for cfg_path in discovered_config_files:
    register_candidate_file(cfg_path)

for raw_dir in config_dirs_raw.split(":"):
    cfg_dir = raw_dir.strip()
    if not cfg_dir or not os.path.isdir(cfg_dir):
        continue
    try:
        entries = sorted(os.listdir(cfg_dir))
    except OSError:
        continue
    for name in entries:
        full_path = os.path.join(cfg_dir, name)
        if os.path.isfile(full_path):
            register_candidate_file(full_path)


def scan_and_parse_config(path):
    try:
        with open(path, "r", encoding="utf-8", errors="replace") as fh:
            raw_lines = fh.read().splitlines()
    except OSError:
        return None

    redacted_fields = set()
    # Pass 1: locate and remember all secrets in the file before extracting ingress rules.
    for raw_line in raw_lines:
        clean_line = strip_yaml_comment(raw_line)
        if not clean_line.strip():
            continue

        # Scan CLI-style flags anywhere in the line
        tokens = split_shell_tokens(clean_line)
        _, flags, _ = sanitize_cli_tokens(tokens)
        redacted_fields.update(flags)

        # Scan YAML / env key-value secrets
        kv_match = re.match(r"^\s*(?:-\s*)?([A-Za-z0-9_.-]+)\s*[:=]\s*(.+?)\s*$", clean_line)
        if kv_match:
            key = kv_match.group(1).strip()
            val = unquote(kv_match.group(2))
            key_norm = key.lower()
            key_parts = set(re.split(r"[-_.]", key_norm))
            if key_norm in SENSITIVE_KV_KEYS or bool(
                key_parts & {"token", "secret", "credential", "credentials", "password", "passwd", "origincert", "apikey", "bearer", "authorization"}
            ):
                remember_secret(val)
                redacted_fields.add(key)

        redact_secrets_in_text(clean_line)

    # Pass 2: parse tunnel name, top-level url, and ingress target rules.
    tunnel_val = None
    ingress_entries = []
    in_ingress = False
    ingress_indent = -1
    current_entry = None
    item_dash_indent = -1
    subkey_indent = -1
    nested_skip_indent = -1

    def flush_entry():
        nonlocal current_entry
        if current_entry and ("service" in current_entry or "hostname" in current_entry):
            ingress_entries.append(current_entry)
        current_entry = None

    for raw_line in raw_lines:
        no_comment = strip_yaml_comment(raw_line)
        if not no_comment.strip():
            continue
        indent = len(no_comment) - len(no_comment.lstrip(" \t"))
        stripped = no_comment.strip()

        if in_ingress:
            if indent < ingress_indent or (indent == ingress_indent and not stripped.startswith("-")):
                flush_entry()
                in_ingress = False
                item_dash_indent = -1
                subkey_indent = -1
                nested_skip_indent = -1

        if not in_ingress:
            m_ing = re.match(r"^ingress\s*:\s*$", stripped)
            if m_ing:
                in_ingress = True
                ingress_indent = indent
                continue

            m_kv = re.match(r"^([A-Za-z0-9_.-]+)\s*:\s*(.+)$", stripped)
            if m_kv and indent == 0:
                k = m_kv.group(1).strip()
                v = unquote(m_kv.group(2))
                kl = k.lower()
                if kl == "tunnel":
                    tunnel_val = redact_secrets_in_text(v)
                elif kl == "url":
                    ingress_entries.append({"service": redact_secrets_in_text(v)})
            continue

        # Inside ingress block
        if stripped.startswith("-"):
            flush_entry()
            current_entry = {}
            item_dash_indent = indent
            subkey_indent = -1
            nested_skip_indent = -1
            after_dash = stripped[1:].strip()
            if after_dash:
                m_item = re.match(r"^([A-Za-z0-9_.-]+)\s*:\s*(.*)$", after_dash)
                if m_item:
                    ik = m_item.group(1).strip().lower()
                    iv = unquote(m_item.group(2))
                    if ik in ("hostname", "path", "service") and iv:
                        current_entry[ik] = redact_secrets_in_text(iv)
            continue

        if current_entry is not None and indent > item_dash_indent:
            if nested_skip_indent != -1:
                if indent > nested_skip_indent:
                    continue
                nested_skip_indent = -1
            if subkey_indent == -1:
                subkey_indent = indent
            if indent == subkey_indent:
                m_sub = re.match(r"^([A-Za-z0-9_.-]+)\s*:\s*(.*)$", stripped)
                if m_sub:
                    ik = m_sub.group(1).strip().lower()
                    iv = unquote(m_sub.group(2))
                    if ik in ("hostname", "path", "service") and iv:
                        current_entry[ik] = redact_secrets_in_text(iv)
                    elif not iv:
                        nested_skip_indent = indent

    flush_entry()

    return {
        "path": path,
        "tunnel": tunnel_val,
        "redacted_fields": sorted(redacted_fields),
        "ingress": ingress_entries,
    }


config_files = []
ingress_targets = []
for cpath in candidate_files:
    parsed = scan_and_parse_config(cpath)
    if parsed is None:
        continue
    config_files.append(parsed)
    for item in parsed["ingress"]:
        target = dict(item)
        target["source"] = cpath
        ingress_targets.append(target)


def sanitize_recursive(obj, parent_key=None):
    if isinstance(obj, str):
        if parent_key in ("path", "source"):
            return obj
        return redact_secrets_in_text(obj)
    if isinstance(obj, list):
        return [sanitize_recursive(v, parent_key=parent_key) for v in obj]
    if isinstance(obj, dict):
        return {k: sanitize_recursive(v, parent_key=k) for k, v in obj.items()}
    return obj


payload = {
    "schema_version": 1,
    "captured_at_utc": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
    "units": units,
    "cloudflared": sanitize_recursive({
        "unit_exec_start_sanitized": unit_exec_start_sanitized,
        "redacted_unit_fields": sorted(redacted_systemd_fields),
        "credential_files_detected_count": credential_files_count,
        "config_files": config_files,
        "ingress_targets": ingress_targets,
    }),
}

serialized = json.dumps(payload, indent=2) + "\n"

tmp_path = None
try:
    with tempfile.NamedTemporaryFile(
        mode="w",
        encoding="utf-8",
        newline="\n",
        dir=backup_dir,
        prefix=".wsl-services-state.json.tmp.",
        delete=False,
    ) as tmp_fh:
        tmp_path = tmp_fh.name
        os.chmod(tmp_path, 0o600)
        if os.geteuid() == 0:
            os.chown(tmp_path, 0, 0)
        tmp_fh.write(serialized)
        tmp_fh.flush()
        os.fsync(tmp_fh.fileno())
    os.replace(tmp_path, snapshot_file)
except Exception as exc:
    if tmp_path and os.path.exists(tmp_path):
        try:
            os.unlink(tmp_path)
        except OSError:
            pass
    sys.stderr.write(f"ERROR: Failed to write snapshot atomically: {exc}\n")
    sys.exit(14)
PY
}

is_benign_systemctl_error() {
  local err_text="$1"
  local lower="${err_text,,}"
  [[ "$lower" == *"not loaded"* ]] ||
    [[ "$lower" == *"does not exist"* ]] ||
    [[ "$lower" == *"not found"* ]] ||
    [[ "$lower" == *"no such file"* ]] ||
    [[ "$lower" == *"not masked"* ]] ||
    [[ "$lower" == *"already masked"* ]]
}

run_systemctl_mutating() {
  local action="$1"
  local unit="$2"
  local out=""
  local rc=0

  set +e
  out="$("$SYSTEMCTL_BIN" "$action" "$unit" 2>&1)"
  rc=$?
  set -e

  if [[ "$rc" -eq 0 ]]; then
    return 0
  fi

  if is_benign_systemctl_error "$out"; then
    echo "INFO: systemctl $action $unit skipped ($out)" >&2
    return 0
  fi

  echo "ERROR: systemctl $action $unit failed (exit $rc): $out" >&2
  exit "$EXIT_PERMISSION_OR_PREREQ"
}

is_unit_file_exists_mask_error() {
  local err_text="$1"
  local unit="$2"
  local frag_path="$3"
  local lower="${err_text,,}"
  if [[ "$lower" == *"already exists"* ]]; then
    return 0
  fi
  [[ "$frag_path" == "/etc/systemd/system/${unit}" ]]
}

mask_or_disable_unit() {
  local unit="$1"
  local enabled="$2"

  if [[ "$enabled" == "masked" || "$enabled" == "masked-runtime" || "$enabled" == "not-found" ]]; then
    return 0
  fi

  local frag_path
  frag_path="$(query_unit_fragment_path "$unit")" || exit $?
  if [[ "$enabled" != "enabled" && "$enabled" != "enabled-runtime" ]] && [[ "$frag_path" == "/etc/systemd/system/${unit}" ]]; then
    return 0
  fi

  local out=""
  local rc=0
  set +e
  out="$("$SYSTEMCTL_BIN" mask "$unit" 2>&1)"
  rc=$?
  set -e

  if [[ "$rc" -eq 0 ]]; then
    return 0
  fi

  if is_benign_systemctl_error "$out"; then
    echo "INFO: systemctl mask $unit skipped ($out)" >&2
    return 0
  fi

  if is_unit_file_exists_mask_error "$out" "$unit" "$frag_path"; then
    local snap_handled=0
    if [[ "$unit" =~ ^snap\.([A-Za-z0-9].*)\.service$ ]] && command -v "$SNAP_BIN" >/dev/null 2>&1; then
      local snap_service="${BASH_REMATCH[1]}"
      local snap_out=""
      local snap_rc=0
      echo "INFO: systemctl mask $unit cannot overwrite unit file in /etc/systemd/system; using $SNAP_BIN stop --disable $snap_service" >&2
      set +e
      snap_out="$("$SNAP_BIN" stop --disable "$snap_service" 2>&1)"
      snap_rc=$?
      set -e
      if [[ "$snap_rc" -ne 0 ]]; then
        echo "ERROR: $SNAP_BIN stop --disable $snap_service failed (exit $snap_rc): $snap_out" >&2
        exit "$EXIT_PERMISSION_OR_PREREQ"
      fi
      snap_handled=1
    fi

    local enabled_after
    enabled_after="$(query_systemctl_field is-enabled "$unit")"
    if [[ "$snap_handled" -eq 0 ]]; then
      if [[ "$enabled_after" != "disabled" && "$enabled_after" != "masked" && "$enabled_after" != "masked-runtime" && "$enabled_after" != "not-found" && "$enabled_after" != "static" && "$enabled_after" != "indirect" ]]; then
        run_systemctl_mutating disable "$unit"
      fi
    elif [[ "$enabled_after" == "enabled" || "$enabled_after" == "enabled-runtime" ]]; then
      local dis_out="" dis_rc=0
      set +e
      dis_out="$("$SYSTEMCTL_BIN" disable "$unit" 2>&1)"
      dis_rc=$?
      set -e
      if [[ "$dis_rc" -ne 0 ]] && ! is_benign_systemctl_error "$dis_out"; then
        echo "WARN: systemctl disable $unit returned $dis_rc after snap stop --disable ($dis_out)" >&2
      fi
    fi
    return 0
  fi

  echo "ERROR: systemctl mask $unit failed (exit $rc): $out" >&2
  exit "$EXIT_PERMISSION_OR_PREREQ"
}

enforce_forbidden_units() {
  local unit triple active sub enabled target_action
  for unit in "${FORBIDDEN_UNITS[@]}"; do
    triple="$(query_unit_triple "$unit")"
    IFS=$'\t' read -r active sub enabled <<<"$triple"

    if is_forbidden_running "$active" "$sub" || [[ "$active" == "deactivating" ]]; then
      run_systemctl_mutating stop "$unit"
    fi

    target_action="$(unit_target_action "$unit")"
    if [[ "$target_action" == "mask" ]]; then
      mask_or_disable_unit "$unit" "$enabled"
    else
      if [[ "$enabled" != "disabled" && "$enabled" != "masked" && "$enabled" != "masked-runtime" && "$enabled" != "not-found" ]]; then
        run_systemctl_mutating disable "$unit"
      fi
    fi
  done
}

main() {
  parse_args "$@"
  local mode="$PARSED_MODE"

  require_cmd "$SYSTEMCTL_BIN"

  if [[ "$mode" == "check" ]]; then
    audit_and_print_summary
    if [[ "$AUDIT_VIOLATIONS" -eq 0 ]]; then
      echo "CHECK PASSED: All forbidden WSL2 services are inactive/not-listening."
      exit "$EXIT_OK"
    else
      echo "CHECK FAILED: One or more forbidden WSL2 services are active or listening." >&2
      exit "$EXIT_POLICY_VIOLATION"
    fi
  fi

  require_cmd python3
  check_apply_authorization

  capture_baseline_snapshot
  enforce_forbidden_units

  audit_and_print_summary
  if [[ "$AUDIT_VIOLATIONS" -eq 0 ]]; then
    echo "APPLY PASSED: Forbidden WSL2 services sanitized; baseline saved to ${BACKUP_DIR}/wsl-services-state.json."
    exit "$EXIT_OK"
  else
    echo "ERROR: One or more forbidden WSL2 services remain active or listening after --apply." >&2
    exit "$EXIT_POLICY_VIOLATION"
  fi
}

main "$@"
