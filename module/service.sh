#!/system/bin/sh
# shellcheck disable=SC1090

umask 077
BASE_DIR=/data/adb/trust_my_certs
LOG_DIR="$BASE_DIR/log"
USER_CONFIG="$BASE_DIR/config.sh"
LOG_RETENTION=5

if [ -f "$USER_CONFIG" ] && [ ! -L "$USER_CONFIG" ] && [ "$(stat -c '%u:%a' "$USER_CONFIG" 2>/dev/null)" = 0:600 ]; then
    . "$USER_CONFIG"
fi
case "$LOG_RETENTION" in
    ''|*[!0-9]*) LOG_RETENTION=5 ;;
esac
[ "$LOG_RETENTION" -ge 1 ] 2>/dev/null || LOG_RETENTION=1

[ -d "$BASE_DIR" ] && [ ! -L "$BASE_DIR" ] &&
    [ "$(stat -c '%u:%a' "$BASE_DIR" 2>/dev/null)" = 0:700 ] || exit 1
[ ! -L "$LOG_DIR" ] || exit 1
mkdir -p "$LOG_DIR" || exit 1
LOG_FILE="$LOG_DIR/boot-completed.$(date '+%Y%m%d-%H%M%S').log"
: > "$LOG_FILE" || exit 1

find "$LOG_DIR" -maxdepth 1 -type f -name 'boot-completed.*.log' 2>/dev/null \
| sort -r \
| awk -v keep="$LOG_RETENTION" 'NR > keep' \
| while IFS= read -r old; do
    rm -f "$old"
done

log() { printf '%s %s\n' "$(date -u '+%Y-%m-%dT%H:%M:%SZ')" "$*" >> "$LOG_FILE"; }

# All supported managers offer late_start service, but only some offer a boot-completed hook.
attempts=0
while [ "$(getprop sys.boot_completed)" != 1 ]; do
    if [ "$attempts" -ge 120 ]; then
        log "WRN UNKNOWN: boot completion not observed"
        exit 0
    fi
    attempts=$((attempts + 1))
    sleep 2
done

boot_id=$(cat /proc/sys/kernel/random/boot_id 2>/dev/null) || boot_id=
case "$boot_id" in
    ''|*[!0-9a-f-]*) log "WRN UNKNOWN: boot ID not available"; exit 0 ;;
esac
MANIFEST="$BASE_DIR/run/$boot_id/applied"
SCAN_LOCK="$BASE_DIR/run/$boot_id/lock"

if [ -d "$SCAN_LOCK" ]; then
    log "WRN UNKNOWN: certificate application in progress"
    exit 0
fi
if [ ! -s "$MANIFEST" ]; then
    log "INF SKIP: no applied custom certificate manifest"
    exit 0
fi

api=$(getprop ro.build.version.sdk)
case "$api" in
    ''|*[!0-9]*) log "WRN UNKNOWN: Android API level not available"; exit 0 ;;
esac
if [ "$api" -le 33 ]; then
    target=/system/etc/security/cacerts
else
    target=/apex/com.android.conscrypt/cacerts
fi

pids=$(pidof system_server 2>/dev/null) || pids=
sys_pid=${pids%% *}
case "$sys_pid" in
    ''|*[!0-9]*) log "WRN UNKNOWN: system_server PID not available"; exit 0 ;;
esac
target_view="/proc/$sys_pid/root$target"
if [ ! -d "$target_view" ] || [ ! -r "$target_view" ] || [ ! -x "$target_view" ]; then
    log "WRN UNKNOWN: cannot inspect $target through system_server (pid $sys_pid)"
    exit 0
fi

valid_entry() {
    [ "${#1}" -eq 64 ] || return 1
    case "$1" in *[!0-9a-f]*) return 1 ;; esac
    case "$2" in ????????.*) ;; *) return 1 ;; esac
    case "${2%.*}" in *[!0-9a-f]*) return 1 ;; esac
    case "${2##*.}" in ''|*[!0-9]*) return 1 ;; esac
    [ -z "$3" ]
}

ok=0
failed=0
if ! while read -r expected name extra || [ -n "$expected$name$extra" ]; do
    if ! valid_entry "$expected" "$name" "$extra"; then
        log "ERR malformed manifest entry"
        failed=$((failed + 1))
        continue
    fi
    if [ ! -f "$target_view/$name" ]; then
        log "ERR MISS: an imported certificate is not visible"
        failed=$((failed + 1))
        continue
    fi
    if actual=$(sha256sum 2>/dev/null < "$target_view/$name") && [ "${actual%% *}" = "$expected" ]; then
        ok=$((ok + 1))
    else
        log "ERR MISMATCH OR UNREADABLE: imported certificate"
        failed=$((failed + 1))
    fi
done < "$MANIFEST"; then
    log "WRN UNKNOWN: cannot read the applied manifest"
    exit 0
fi
if [ -d "$SCAN_LOCK" ] || { [ "$ok" -eq 0 ] && [ "$failed" -eq 0 ]; }; then
    log "WRN UNKNOWN: applied state changed during verification or has no entries"
    exit 0
fi

log "INF system_server view: $ok visible with matching bytes, $failed failed; TLS trust not tested"
[ "$failed" -eq 0 ]
