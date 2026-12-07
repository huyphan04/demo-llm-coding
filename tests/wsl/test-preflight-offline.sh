#!/usr/bin/env bash
set -uo pipefail

# Offline test suite for scripts/wsl/preflight.sh (T-304, RFC 3.2 / 3.3 / 5.3).
# Pure contract test: config dir, models dir, nvidia-smi, /dev/dxg, ss and
# systemctl are all mocked in a temp dir. No real WSL/service state is touched.
# Precedence under test: 14(env) -> 12 -> 11 -> 14(files) -> 10.

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd -- "${SCRIPT_DIR}/../.." && pwd)"
PREFLIGHT="${PREFLIGHT_SH:-${REPO_ROOT}/scripts/wsl/preflight.sh}"

PASS_COUNT=0
FAIL_COUNT=0

T="$(mktemp -d /tmp/local-ai-preflight-test.XXXXXX)"
CFG="${T}/etc"
MODELS="${T}/models"
BIN="${T}/bin"
OUTLOG="${T}/all-output.log"
DXG="${T}/dxg"
MOCKSTATE="${T}/mockstate"
mkdir -p "$CFG" "$MODELS" "$BIN" "$MOCKSTATE"
: > "$OUTLOG"

cleanup() {
	chmod -R u+rwx "$T" 2>/dev/null || true
	rm -rf -- "$T"
}
trap cleanup EXIT

pass() { PASS_COUNT=$((PASS_COUNT + 1)); printf '[PASS] %s\n' "$1"; }
fail() { FAIL_COUNT=$((FAIL_COUNT + 1)); printf '[FAIL] %s\n' "$1"; }

# ---- mocks (ss, systemctl, nvidia-smi) driven by files in $MOCKSTATE ----
cat > "${BIN}/ss" <<'EOF'
#!/usr/bin/env bash
[[ -f "${MOCKSTATE}/ss.out" ]] && cat -- "${MOCKSTATE}/ss.out"
exit 0
EOF
cat > "${BIN}/systemctl" <<'EOF'
#!/usr/bin/env bash
# Only `is-active [--quiet] <unit>` is supported.
unit=""
for a in "$@"; do [[ "$a" == -* || "$a" == is-active ]] || unit="$a"; done
if [[ "${1:-}" == "is-active" ]] && grep -qxF -- "$unit" "${MOCKSTATE}/active" 2>/dev/null; then
	[[ " $* " == *" --quiet "* ]] || echo active
	exit 0
fi
[[ " $* " == *" --quiet "* ]] || echo inactive
exit 3
EOF
cat > "${BIN}/nvidia-smi" <<'EOF'
#!/usr/bin/env bash
rc="$(cat -- "${MOCKSTATE}/smi.rc" 2>/dev/null || echo 0)"
[[ "$rc" == 0 ]] && cat -- "${MOCKSTATE}/smi.out"
exit "$rc"
EOF
chmod +x "${BIN}/ss" "${BIN}/systemctl" "${BIN}/nvidia-smi"
export MOCKSTATE

KEY_GOOD="$(head -c 24 /dev/urandom | od -An -tx1 | tr -d ' \n')"
KEY_SHORT="$(head -c 15 /dev/urandom | od -An -tx1 | tr -d ' \n')"
KEY_PAD="  $(head -c 14 /dev/urandom | od -An -tx1 | tr -d ' \n')  "
KEY_TRIM_OK="$(head -c 16 /dev/urandom | od -An -tx1 | tr -d ' \n')"
KEY_SECRETS=("$KEY_GOOD" "$KEY_SHORT" "$KEY_PAD" "$KEY_TRIM_OK")

IS_ROOT=0
[[ "$(id -u)" == 0 ]] && IS_ROOT=1

VAR_ORDER=(
	LOCAL_AI_ROLE LOCAL_AI_HOST LOCAL_AI_PORT LOCAL_AI_MODEL_PATH LOCAL_AI_ALIAS
	LOCAL_AI_CTX_SIZE LOCAL_AI_PARALLEL LOCAL_AI_BATCH_SIZE LOCAL_AI_UBATCH_SIZE
	LOCAL_AI_CACHE_TYPE_K LOCAL_AI_CACHE_TYPE_V LOCAL_AI_CACHE_RAM_MIB
	LOCAL_AI_LOAD_MODE LOCAL_AI_MIN_FREE_VRAM_MIB LOCAL_AI_API_KEY_FILE
	LOCAL_AI_CORS_ORIGINS
)

reset_fixture() {
	chmod -R u+rwx "$CFG" "$MODELS" 2>/dev/null || true
	rm -rf -- "$CFG" "$MODELS" "$DXG"
	mkdir -p "$CFG" "$MODELS"
	printf '%s\n' "$KEY_GOOD" > "${CFG}/api.key"
	: > "${MODELS}/active-agent.gguf"
	: > "$DXG"
	: > "${MOCKSTATE}/ss.out"
	: > "${MOCKSTATE}/active"
	echo 12000 > "${MOCKSTATE}/smi.out"
	echo 0 > "${MOCKSTATE}/smi.rc"
}

write_env() {
	local -A v=(
		[LOCAL_AI_ROLE]=agent
		[LOCAL_AI_HOST]=127.0.0.1
		[LOCAL_AI_PORT]=9931
		[LOCAL_AI_MODEL_PATH]="${MODELS}/active-agent.gguf"
		[LOCAL_AI_ALIAS]=local-coder-agent
		[LOCAL_AI_CTX_SIZE]=32768
		[LOCAL_AI_PARALLEL]=1
		[LOCAL_AI_BATCH_SIZE]=2048
		[LOCAL_AI_UBATCH_SIZE]=512
		[LOCAL_AI_CACHE_TYPE_K]=q8_0
		[LOCAL_AI_CACHE_TYPE_V]=q8_0
		[LOCAL_AI_CACHE_RAM_MIB]=4096
		[LOCAL_AI_LOAD_MODE]=auto
		[LOCAL_AI_MIN_FREE_VRAM_MIB]=9500
		[LOCAL_AI_API_KEY_FILE]="${CFG}/api.key"
		[LOCAL_AI_CORS_ORIGINS]=localhost
	)
	local -A del=()
	local m
	for m in "$@"; do
		case "$m" in
			-LOCAL_AI_*) del["${m#-}"]=1 ;;
			LOCAL_AI_*=*) v["${m%%=*}"]="${m#*=}" ;;
		esac
	done
	local name
	: > "${CFG}/agent.env"
	for name in "${VAR_ORDER[@]}"; do
		[[ -n "${del[$name]:-}" ]] && continue
		printf '%s=%s\n' "$name" "${v[$name]}" >> "${CFG}/agent.env"
	done
}

# check NAME EXPECTED_RC [mods...]
#   VAR=value / -VAR   edit the env file
#   @no-env @cr @env-unreadable @listen[=port] @active=<unit> @key=<content>
#   @key-missing @key-unreadable @model-missing @smi-fail @free=<MiB> @smi-out=<text>
#   @dxg-missing @dxg-ro
check() {
	local name="$1" expect="$2"
	shift 2
	reset_fixture
	local envmods=() m
	for m in "$@"; do
		case "$m" in
			@*) ;;
			*) envmods+=("$m") ;;
		esac
	done
	write_env "${envmods[@]+"${envmods[@]}"}"
	local skip=""
	for m in "$@"; do
		case "$m" in
			@no-env) rm -f -- "${CFG}/agent.env" ;;
			@cr) sed -i '3s/$/\r/' "${CFG}/agent.env" ;;
			@nul) printf '\0' >> "${CFG}/agent.env" ;;
			@env-unreadable) if ((IS_ROOT)); then skip="root bypasses chmod"; else chmod 000 "${CFG}/agent.env"; fi ;;
			@listen) printf 'LISTEN 0      4096       127.0.0.1:9931       0.0.0.0:*\n' > "${MOCKSTATE}/ss.out" ;;
			@listen=*) printf 'LISTEN 0      4096       127.0.0.1:%s       0.0.0.0:*\n' "${m#@listen=}" > "${MOCKSTATE}/ss.out" ;;
			@active=*) printf '%s\n' "${m#@active=}" >> "${MOCKSTATE}/active" ;;
			@key=*) printf '%s\n' "${m#@key=}" > "${CFG}/api.key" ;;
			@key-missing) rm -f -- "${CFG}/api.key" ;;
			@key-unreadable) if ((IS_ROOT)); then skip="root bypasses chmod"; else chmod 000 "${CFG}/api.key"; fi ;;
			@model-missing) rm -f -- "${MODELS}/active-agent.gguf" ;;
			@smi-fail) echo 1 > "${MOCKSTATE}/smi.rc" ;;
			@free=*) echo "${m#@free=}" > "${MOCKSTATE}/smi.out" ;;
			@smi-out=*) printf '%s\n' "${m#@smi-out=}" > "${MOCKSTATE}/smi.out" ;;
			@dxg-missing) rm -f -- "$DXG" ;;
			@dxg-ro) if ((IS_ROOT)); then skip="root bypasses chmod"; else chmod 400 "$DXG"; fi ;;
		esac
	done
	if [[ -n "$skip" ]]; then
		printf '[SKIP] %s (%s)\n' "$name" "$skip"
		return 0
	fi
	local out="${T}/run.out" err="${T}/run.err" rc
	PATH="${BIN}:${PATH}" \
		LOCAL_AI_CONFIG_DIR="$CFG" LOCAL_AI_MODELS_DIR="$MODELS" \
		LOCAL_AI_NVIDIA_SMI="${BIN}/nvidia-smi" LOCAL_AI_DXG_PATH="$DXG" \
		bash "$PREFLIGHT" agent > "$out" 2> "$err" < /dev/null
	rc=$?
	cat -- "$out" "$err" >> "$OUTLOG"
	if [[ "$rc" == "$expect" ]]; then
		pass "${name} -> rc ${expect}"
	else
		fail "${name}: expected rc ${expect}, got ${rc}"
		sed 's/^/        /' "$err" | head -n 3
	fi
}

printf '=== Group 1: static checks ===\n'

SH_FILES=(scripts/wsl/preflight.sh scripts/wsl/deploy-service.sh)
for f in "${SH_FILES[@]}" tests/wsl/test-preflight-offline.sh; do
	if [[ ! -f "${REPO_ROOT}/${f}" ]]; then
		fail "exists: ${f}"
		continue
	fi
	if bash -n "${REPO_ROOT}/${f}" 2>/dev/null; then pass "bash -n ${f}"; else fail "bash -n ${f}"; fi
	if grep -q $'\r' "${REPO_ROOT}/${f}"; then fail "no CR bytes: ${f}"; else pass "no CR bytes: ${f}"; fi
done

mode_of() {
	local out
	out="$(git -c safe.directory='*' -C "$REPO_ROOT" ls-files -s -- "$1" 2>/dev/null | awk '{print $1}')"
	if [[ -z "$out" && -f "${REPO_ROOT}/.git" ]] && command -v wslpath >/dev/null 2>&1; then
		local gd gd_wsl
		gd="$(sed -n 's/^gitdir:[[:space:]]*//p' "${REPO_ROOT}/.git" | tr -d '\r' | head -n 1)"
		if [[ "$gd" =~ ^[A-Za-z]:[/\\] ]]; then
			gd_wsl="$(wslpath -u "$gd" 2>/dev/null || true)"
			if [[ -n "$gd_wsl" ]]; then
				out="$(git -c safe.directory='*' --git-dir="$gd_wsl" --work-tree="$REPO_ROOT" ls-files -s -- "$1" 2>/dev/null | awk '{print $1}')"
			fi
		fi
	fi
	printf '%s\n' "$out"
}
for f in scripts/wsl/preflight.sh scripts/wsl/deploy-service.sh tests/wsl/test-preflight-offline.sh; do
	got="$(mode_of "$f")"
	if [[ "$got" == 100755 ]]; then pass "git mode 100755: ${f}"; else fail "git mode of ${f}: expected 100755, got '${got}'"; fi
done
got="$(mode_of systemd/local-ai@.service)"
if [[ "$got" == 100644 ]]; then pass "git mode 100644: systemd/local-ai@.service"; else fail "git mode of systemd/local-ai@.service: expected 100644, got '${got}'"; fi

UNIT="${REPO_ROOT}/systemd/local-ai@.service"
if [[ ! -f "$UNIT" ]]; then
	fail "exists: systemd/local-ai@.service"
else
	if grep -q $'\r' "$UNIT"; then fail "no CR bytes: local-ai@.service"; else pass "no CR bytes: local-ai@.service"; fi
	directives=(
		'StartLimitIntervalSec=60' 'StartLimitBurst=3'
		'Type=simple' 'User=local-ai' 'Group=local-ai' 'SupplementaryGroups=video render'
		'EnvironmentFile=-/etc/local-ai/%i.env'
		'ExecStartPre=/opt/local-ai/scripts/preflight.sh %i'
		'ExecStart=/opt/local-ai/current/llama-server'
		'--host ${LOCAL_AI_HOST}' '--port ${LOCAL_AI_PORT}' '-m ${LOCAL_AI_MODEL_PATH}'
		'--alias ${LOCAL_AI_ALIAS}' '--fit off' '-ngl 999' '-c ${LOCAL_AI_CTX_SIZE}'
		'-np ${LOCAL_AI_PARALLEL}' '-b ${LOCAL_AI_BATCH_SIZE}' '-ub ${LOCAL_AI_UBATCH_SIZE}'
		'-fa on' '-ctk ${LOCAL_AI_CACHE_TYPE_K}' '-ctv ${LOCAL_AI_CACHE_TYPE_V}'
		'--cache-ram ${LOCAL_AI_CACHE_RAM_MIB}' '--load-mode ${LOCAL_AI_LOAD_MODE}'
		'--api-key-file ${LOCAL_AI_API_KEY_FILE}' '--cors-origins ${LOCAL_AI_CORS_ORIGINS}'
		'--timeout 1200' '--no-webui'
		'Restart=on-failure' 'RestartSec=3' 'RestartPreventExitStatus=10 11 12 14'
		'MemoryHigh=28G' 'MemoryMax=32G' 'OOMScoreAdjust=-200' 'NoNewPrivileges=true' 'PrivateTmp=true'
		'ProtectSystem=strict' 'ProtectHome=true'
		'ReadOnlyPaths=-/opt/local-ai -/var/lib/local-ai/models -/etc/local-ai'
		'IPAddressDeny=any' 'IPAddressAllow=127.0.0.1/32'
		'RestrictAddressFamilies=AF_INET AF_UNIX AF_NETLINK'
		'DevicePolicy=closed' 'DeviceAllow=/dev/dxg rw'
		'CapabilityBoundingSet=' 'RestrictNamespaces=true' 'LockPersonality=true'
		'ProtectKernelTunables=true' 'ProtectKernelModules=true' 'ProtectControlGroups=true'
		'ProtectKernelLogs=true' 'RestrictSUIDSGID=true' 'RestrictRealtime=true'
		'SystemCallArchitectures=native'
		'WantedBy=multi-user.target'
	)
	for d in "${directives[@]}"; do
		if grep -qF -- "$d" "$UNIT"; then pass "unit has: ${d}"; else fail "unit missing: ${d}"; fi
	done
	unit_sec="$(awk '/^\[Unit\]/{on=1;next} /^\[/{on=0} on{print}' "$UNIT")"
	svc_sec="$(awk '/^\[Service\]/{on=1;next} /^\[/{on=0} on{print}' "$UNIT")"
	if grep -qF 'StartLimitIntervalSec=60' <<<"$unit_sec" && grep -qF 'StartLimitBurst=3' <<<"$unit_sec" &&
	   ! grep -qF 'StartLimit' <<<"$svc_sec"; then
		pass "unit places StartLimitIntervalSec/StartLimitBurst in [Unit], not [Service]"
	else
		fail "unit places StartLimitIntervalSec/StartLimitBurst in [Unit], not [Service]"
	fi
	allowed=" --host --port -m --alias --fit -ngl -c -np -b -ub -fa -ctk -ctv --cache-ram --load-mode --api-key-file --cors-origins --timeout --no-webui "
	flags="$(awk '/^ExecStart=/{on=1} on{print} on && !/\\$/{exit}' "$UNIT" | grep -oE '(^|[[:space:]])--?[a-z][a-z-]*' | tr -d ' \t' | sort -u)"
	extra=""
	while IFS= read -r fl; do
		[[ -z "$fl" ]] && continue
		[[ "$allowed" == *" ${fl} "* ]] || extra+="${fl} "
	done <<< "$flags"
	if [[ -z "$extra" ]]; then pass "ExecStart has no extra llama-server flags (e.g. --jinja)"; else fail "ExecStart has unexpected flags: ${extra}"; fi
	if grep -qE -- '--jinja|--mlock|--api-key([[:space:]]|$)|0\.0\.0\.0' "$UNIT"; then fail "unit contains forbidden flag/value"; else pass "unit has no --jinja/--mlock/--api-key/0.0.0.0"; fi
fi

printf '\n=== Group 2: success path and env file (exit 14 / 12) ===\n'
check "valid profile" 0
check "env file missing" 14 @no-env
check "env file unreadable" 14 @env-unreadable
check "env with CR byte" 12 @cr
check "env with NUL byte" 12 @nul

reset_fixture
write_env
if PATH="${BIN}:${PATH}" LOCAL_AI_CONFIG_DIR="${CFG}/" LOCAL_AI_MODELS_DIR="${MODELS}/" \
	LOCAL_AI_NVIDIA_SMI="${BIN}/nvidia-smi" LOCAL_AI_DXG_PATH="$DXG" \
	bash "$PREFLIGHT" agent >/dev/null 2>&1; then
	pass "trailing slash on LOCAL_AI_CONFIG_DIR and LOCAL_AI_MODELS_DIR -> rc 0"
else
	fail "trailing slash on LOCAL_AI_CONFIG_DIR and LOCAL_AI_MODELS_DIR -> expected rc 0"
fi

printf '\n=== Group 3: all 16 variables, missing -> 12 ===\n'
for name in "${VAR_ORDER[@]}"; do
	check "missing ${name}" 12 "-${name}"
done

printf '\n=== Group 4: schema boundaries (RFC 5.3) -> 12 / 0 ===\n'
check "ROLE=fim differs from arg agent" 12 LOCAL_AI_ROLE=fim
check "ROLE=other" 12 LOCAL_AI_ROLE=other
check "ROLE empty" 12 LOCAL_AI_ROLE=
check "PORT 1024" 0 LOCAL_AI_PORT=1024
check "PORT 65535" 0 LOCAL_AI_PORT=65535
check "PORT 1023" 12 LOCAL_AI_PORT=1023
check "PORT 65536" 12 LOCAL_AI_PORT=65536
check "PORT abc" 12 LOCAL_AI_PORT=abc
check "PORT empty" 12 LOCAL_AI_PORT=
check "MODEL_PATH relative" 12 LOCAL_AI_MODEL_PATH=active-agent.gguf
check "MODEL_PATH outside models dir" 12 LOCAL_AI_MODEL_PATH=/tmp/other.gguf
check "MODEL_PATH prefix lookalike" 12 "LOCAL_AI_MODEL_PATH=${MODELS}x/active-agent.gguf"
check "ALIAS uppercase" 12 LOCAL_AI_ALIAS=Local-Coder
check "ALIAS underscore" 12 LOCAL_AI_ALIAS=local_coder
check "ALIAS empty" 12 LOCAL_AI_ALIAS=
check "ALIAS digits" 0 LOCAL_AI_ALIAS=a1-b2
check "CTX 4096" 0 LOCAL_AI_CTX_SIZE=4096
check "CTX 4352 (17*256)" 0 LOCAL_AI_CTX_SIZE=4352
check "CTX 65536" 0 LOCAL_AI_CTX_SIZE=65536
check "CTX 65792 (257*256)" 0 LOCAL_AI_CTX_SIZE=65792
check "CTX 131072" 0 LOCAL_AI_CTX_SIZE=131072
check "CTX 262144 (max, 1024*256)" 0 LOCAL_AI_CTX_SIZE=262144
check "CTX 4095" 12 LOCAL_AI_CTX_SIZE=4095
check "CTX 4097" 12 LOCAL_AI_CTX_SIZE=4097
check "CTX 8000 not multiple of 256" 12 LOCAL_AI_CTX_SIZE=8000
check "CTX 65537 (not multiple of 256)" 12 LOCAL_AI_CTX_SIZE=65537
check "CTX 262143 (not multiple of 256)" 12 LOCAL_AI_CTX_SIZE=262143
check "CTX 262145 (> max)" 12 LOCAL_AI_CTX_SIZE=262145
check "CTX 262400 (1025*256 > max)" 12 LOCAL_AI_CTX_SIZE=262400
check "CTX abc" 12 LOCAL_AI_CTX_SIZE=abc
check "PARALLEL 2" 0 LOCAL_AI_PARALLEL=2
check "PARALLEL 0" 12 LOCAL_AI_PARALLEL=0
check "PARALLEL 3" 12 LOCAL_AI_PARALLEL=3
check "BATCH 0" 12 LOCAL_AI_BATCH_SIZE=0
check "BATCH abc" 12 LOCAL_AI_BATCH_SIZE=abc
check "BATCH -1" 12 LOCAL_AI_BATCH_SIZE=-1
check "UBATCH 0" 12 LOCAL_AI_UBATCH_SIZE=0
check "UBATCH abc" 12 LOCAL_AI_UBATCH_SIZE=abc
check "UBATCH == BATCH" 0 LOCAL_AI_UBATCH_SIZE=2048
check "UBATCH > BATCH" 12 LOCAL_AI_UBATCH_SIZE=2049
check "UBATCH 4096 > BATCH 2048" 12 LOCAL_AI_UBATCH_SIZE=4096
check "K=V=f16" 0 LOCAL_AI_CACHE_TYPE_K=f16 LOCAL_AI_CACHE_TYPE_V=f16
check "K=V=bf16" 0 LOCAL_AI_CACHE_TYPE_K=bf16 LOCAL_AI_CACHE_TYPE_V=bf16
check "K=V=f8_e4m3" 0 LOCAL_AI_CACHE_TYPE_K=f8_e4m3 LOCAL_AI_CACHE_TYPE_V=f8_e4m3
check "K=V=q8_0" 0 LOCAL_AI_CACHE_TYPE_K=q8_0 LOCAL_AI_CACHE_TYPE_V=q8_0
check "K=V=q4_0" 0 LOCAL_AI_CACHE_TYPE_K=q4_0 LOCAL_AI_CACHE_TYPE_V=q4_0
check "K=f16 V=q8_0" 12 LOCAL_AI_CACHE_TYPE_K=f16 LOCAL_AI_CACHE_TYPE_V=q8_0
check "K=q8_0 V=f16" 12 LOCAL_AI_CACHE_TYPE_K=q8_0 LOCAL_AI_CACHE_TYPE_V=f16
check "K=bf16 V=f8_e4m3" 12 LOCAL_AI_CACHE_TYPE_K=bf16 LOCAL_AI_CACHE_TYPE_V=f8_e4m3
check "K=f8_e4m3 V=q8_0" 12 LOCAL_AI_CACHE_TYPE_K=f8_e4m3 LOCAL_AI_CACHE_TYPE_V=q8_0
check "K=V=q5_0 not in set" 12 LOCAL_AI_CACHE_TYPE_K=q5_0 LOCAL_AI_CACHE_TYPE_V=q5_0
check "K=V=f32 not in set" 12 LOCAL_AI_CACHE_TYPE_K=f32 LOCAL_AI_CACHE_TYPE_V=f32
check "K empty" 12 LOCAL_AI_CACHE_TYPE_K=
check "CACHE_RAM 0" 0 LOCAL_AI_CACHE_RAM_MIB=0
check "CACHE_RAM 6144" 0 LOCAL_AI_CACHE_RAM_MIB=6144
check "CACHE_RAM 8192" 0 LOCAL_AI_CACHE_RAM_MIB=8192
check "CACHE_RAM 16384 (max)" 0 LOCAL_AI_CACHE_RAM_MIB=16384
check "CACHE_RAM 16385 (> max)" 12 LOCAL_AI_CACHE_RAM_MIB=16385
check "CACHE_RAM -1" 12 LOCAL_AI_CACHE_RAM_MIB=-1
check "CACHE_RAM abc" 12 LOCAL_AI_CACHE_RAM_MIB=abc
for lm in mmap none dio; do check "LOAD_MODE ${lm}" 0 "LOCAL_AI_LOAD_MODE=${lm}"; done
check "LOAD_MODE bad" 12 LOCAL_AI_LOAD_MODE=turbo
check "LOAD_MODE empty" 12 LOCAL_AI_LOAD_MODE=
check "MIN_FREE 8500" 0 LOCAL_AI_MIN_FREE_VRAM_MIB=8500
check "MIN_FREE 8499" 12 LOCAL_AI_MIN_FREE_VRAM_MIB=8499
check "MIN_FREE abc" 12 LOCAL_AI_MIN_FREE_VRAM_MIB=abc
check "KEY_FILE not the api.key path" 12 LOCAL_AI_API_KEY_FILE=/etc/passwd
check "KEY_FILE relative" 12 LOCAL_AI_API_KEY_FILE=api.key
check "CORS *" 12 'LOCAL_AI_CORS_ORIGINS=*'
check "CORS example.com" 12 LOCAL_AI_CORS_ORIGINS=example.com
check "CORS empty" 12 LOCAL_AI_CORS_ORIGINS=

printf '\n=== Group 5: network / process policy -> 11 ===\n'
check "HOST 0.0.0.0" 11 LOCAL_AI_HOST=0.0.0.0
check "HOST localhost" 11 LOCAL_AI_HOST=localhost
check "HOST empty" 11 LOCAL_AI_HOST=
check "port 9931 LISTEN" 11 @listen
check "other port LISTEN only" 0 @listen=9932
check "port prefix 99310 LISTEN only" 0 @listen=99310
check "custom PORT busy" 11 LOCAL_AI_PORT=2000 @listen=2000
check "cloudflared active" 11 @active=cloudflared.service
check "ollama listener active" 11 @active=snap.ollama.listener.service
check "ssh.socket active" 11 @active=ssh.socket
check "ssh.service active" 11 @active=ssh.service
check "unrelated unit active" 0 @active=postgresql.service

printf '\n=== Group 6: files -> 14 ===\n'
check "key file missing" 14 @key-missing
check "key file unreadable" 14 @key-unreadable
check "key 15 bytes (<32)" 14 "@key=${KEY_SHORT}"
check "key padded whitespace (<32 trimmed / contains spaces)" 14 "@key=${KEY_PAD}"
check "key comment line >=32 chars" 14 "@key=#0123456789abcdef0123456789abcdef0123456789"
check "key multiline split keys" 14 $'@key=0123456789abcdef01\n0123456789abcdef02'
check "key with CR byte" 14 $'@key=0123456789abcdef0123456789abcdef\r'
check "key exactly 32 after trim" 0 "@key=${KEY_TRIM_OK}"
check "key long" 0 "@key=${KEY_GOOD}"
check "model file missing" 14 @model-missing

printf '\n=== Group 7: hardware -> 10 ===\n'
check "dxg missing" 10 @dxg-missing
check "dxg read-only" 10 @dxg-ro
check "nvidia-smi fails" 10 @smi-fail
check "nvidia-smi garbage" 10 @smi-out=garbage
check "free 9499 < min 9500" 10 @free=9499
check "free 9500 == min" 0 @free=9500
check "free 8500 vs MIN 8500" 0 LOCAL_AI_MIN_FREE_VRAM_MIB=8500 @free=8500
check "free 8499 vs MIN 8500" 10 LOCAL_AI_MIN_FREE_VRAM_MIB=8500 @free=8499

printf '\n=== Group 8: precedence 14(env) -> 12 -> 11 -> 14(files) -> 10 ===\n'
check "no env beats listen+cloudflared" 14 @no-env @listen @active=cloudflared.service @smi-fail
check "schema 12 beats HOST!=127" 12 LOCAL_AI_HOST=0.0.0.0 LOCAL_AI_PORT=abc
check "schema 12 beats busy port" 12 LOCAL_AI_CTX_SIZE=4097 @listen
check "CR 12 beats key missing" 12 @cr @key-missing
check "11 beats missing key" 11 @listen @key-missing
check "11 beats missing model" 11 @active=cloudflared.service @model-missing
check "11 beats hardware" 11 @listen @smi-fail
check "HOST 11 beats hardware" 11 LOCAL_AI_HOST=0.0.0.0 @dxg-missing
check "14 files beats 10" 14 @key-missing @smi-fail @dxg-missing
check "model 14 beats 10" 14 @model-missing @free=0

printf '\n=== Group 9: API key never printed ===\n'
leaked=0
for k in "${KEY_SECRETS[@]}"; do
	t="$(printf '%s' "$k" | tr -d '[:space:]')"
	if grep -qF -- "$t" "$OUTLOG" || grep -qF -- "${t:0:12}" "$OUTLOG"; then leaked=1; fi
done
if ((leaked)); then fail "key content leaked into stdout/stderr"; else pass "no key content in stdout/stderr of $(grep -c . "$OUTLOG" || true) output lines"; fi

printf '\n=== Group 10: deploy-service.sh offline boundaries ===\n'
DEPLOY="${REPO_ROOT}/scripts/wsl/deploy-service.sh"
bash "$DEPLOY" >/dev/null 2>&1; d_rc=$?
if [[ "$d_rc" == 12 ]]; then pass "deploy-service.sh missing args -> rc 12"; else fail "deploy-service.sh missing args: expected 12, got ${d_rc}"; fi
bash "$DEPLOY" --bogus >/dev/null 2>&1; d_rc=$?
if [[ "$d_rc" == 12 ]]; then pass "deploy-service.sh unknown flag -> rc 12"; else fail "deploy-service.sh unknown flag: expected 12, got ${d_rc}"; fi

DEPLOY_ROOT="${T}/deploy-root"
SPACE_DIR="${T}/profile with spaces"
mkdir -p "$DEPLOY_ROOT" "$SPACE_DIR"
cp -- "${REPO_ROOT}/profiles/agent.env" "${SPACE_DIR}/agent.env"
cat > "${BIN}/getent" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
cat > "${BIN}/systemctl-deploy" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
chmod +x "${BIN}/getent" "${BIN}/systemctl-deploy"

sed 's/^LOCAL_AI_ROLE=agent$/LOCAL_AI_ROLE="agent"/' "${SPACE_DIR}/agent.env" > "${SPACE_DIR}/quoted.env"
PATH="${BIN}:${PATH}" LOCAL_AI_ALLOW_NONROOT_TMP=1 LOCAL_AI_DEPLOY_ROOT="$DEPLOY_ROOT" LOCAL_AI_SYSTEMCTL_BIN="${BIN}/systemctl-deploy" \
	bash "$DEPLOY" --role agent --profile "${SPACE_DIR}/quoted.env" >/dev/null 2>&1; d_rc=$?
if [[ "$d_rc" == 12 ]]; then pass "deploy-service.sh rejects quoted LOCAL_AI_ROLE=\"agent\" -> rc 12"; else fail "deploy-service.sh quoted LOCAL_AI_ROLE: expected 12, got ${d_rc}"; fi

mkdir -p "${DEPLOY_ROOT}/etc/local-ai"
printf '#comment_longer_than_32_characters_0123456789\n' > "${DEPLOY_ROOT}/etc/local-ai/api.key"
PATH="${BIN}:${PATH}" LOCAL_AI_ALLOW_NONROOT_TMP=1 LOCAL_AI_DEPLOY_ROOT="$DEPLOY_ROOT" LOCAL_AI_SYSTEMCTL_BIN="${BIN}/systemctl-deploy" \
	bash "$DEPLOY" --role agent --profile "${SPACE_DIR}/agent.env" >/dev/null 2>&1; d_rc=$?
if [[ "$d_rc" == 0 ]]; then pass "deploy-service.sh in /tmp deploy root with spaced profile path -> rc 0"; else fail "deploy-service.sh /tmp deploy: expected 0, got ${d_rc}"; fi
gen_key="$(cat -- "${DEPLOY_ROOT}/etc/local-ai/api.key" 2>/dev/null || true)"
if [[ "$gen_key" =~ ^[0-9a-f]{64}$ ]]; then
	pass "deploy-service.sh replaced invalid #comment api.key with 64-hex CSPRNG key"
else
	fail "deploy-service.sh api.key regeneration check"
fi
PATH="${BIN}:${PATH}" LOCAL_AI_ALLOW_NONROOT_TMP=1 LOCAL_AI_DEPLOY_ROOT="$DEPLOY_ROOT" LOCAL_AI_SYSTEMCTL_BIN="${BIN}/systemctl-deploy" \
	bash "$DEPLOY" --role agent --profile "${SPACE_DIR}/agent.env" >/dev/null 2>&1; d_rc=$?
gen_key2="$(cat -- "${DEPLOY_ROOT}/etc/local-ai/api.key" 2>/dev/null || true)"
if [[ "$d_rc" == 0 && "$gen_key" == "$gen_key2" ]]; then
	pass "deploy-service.sh second run preserved valid api.key (idempotent)"
else
	fail "deploy-service.sh second run idempotency"
fi

printf '\n=== Summary ===\nPASS=%d FAIL=%d\n' "$PASS_COUNT" "$FAIL_COUNT"
((FAIL_COUNT == 0))
