#!/system/bin/sh
# shellcheck disable=SC1090

umask 077
BASE_DIR=/data/adb/trust_my_certs
LOG_DIR="$BASE_DIR/log"
USER_CONFIG="$BASE_DIR/config.sh"
. "${0%/*}/runtime.sh"

if [ -f "$USER_CONFIG" ] && [ ! -L "$USER_CONFIG" ] && [ "$(stat -c '%u:%a' "$USER_CONFIG" 2>/dev/null)" = 0:600 ]; then
    . "$USER_CONFIG"
fi
[ -d "$BASE_DIR" ] && [ ! -L "$BASE_DIR" ] &&
    [ "$(stat -c '%u:%a' "$BASE_DIR" 2>/dev/null)" = 0:700 ] || exit 1
[ ! -L "$LOG_DIR" ] || exit 1
mkdir -p "$LOG_DIR" || exit 1
open_log boot-completed || exit 1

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
if [ ! -f "$MANIFEST" ]; then
    log "WRN No applied CA store; check the startup log."
    exit 0
fi

api=$(getprop ro.build.version.sdk)
case "$api" in
    ''|*[!0-9]*) log "WRN UNKNOWN: Android API level not available"; exit 0 ;;
esac
target=$(select_store "$api") || { log "ERR Cannot access the system CA directory."; exit 1; }
live="$BASE_DIR/run/$boot_id/live"
before=$(path_id "$MANIFEST") || { log "ERR Cannot inspect manifest."; exit 1; }

# Compare views read-only. A visible CA file does not imply application trust.
views=
for process in system_server zygote zygote64; do
    pids=$(pidof "$process" 2>/dev/null) || pids=
    if [ -z "$pids" ]; then
        [ "$process" != system_server ] && continue
        log "WRN UNKNOWN: system_server unavailable."
        exit 0
    fi
    for pid in $pids; do
        view="/proc/$pid/root$target"
        if [ ! -r "$view" ] || [ ! -x "$view" ]; then
            log "WRN UNKNOWN: cannot inspect $target through $process."
            exit 0
        fi
        if ! same_dir "$view" "$live"; then
            log "ERR $process sees a different $target; check conflicting mounts."
            exit 1
        fi
        if [ "$process" = system_server ]; then target_view="$view"; fi
    done
    views="${views:+$views,}$process"
done

valid_entry() {
    [ "${#1}" -eq 64 ] || return 1
    case "$1" in *[!0-9a-f]*) return 1 ;; esac
    case "$2" in ????????.*) ;; *) return 1 ;; esac
    case "${2%.*}" in *[!0-9a-f]*) return 1 ;; esac
    case "${2##*.}" in ''|*[!0-9]*) return 1 ;; esac
    [ -z "$3" ]
}

ok=0
invalid=0
missing=0
mismatch=0
if ! while read -r expected name extra || [ -n "$expected$name$extra" ]; do
    if ! valid_entry "$expected" "$name" "$extra"; then
        invalid=$((invalid + 1))
    elif [ ! -f "$target_view/$name" ]; then
        missing=$((missing + 1))
    elif actual=$(sha256sum 2>/dev/null < "$target_view/$name") && [ "${actual%% *}" = "$expected" ]; then
        ok=$((ok + 1))
    else
        mismatch=$((mismatch + 1))
    fi
done < "$MANIFEST"; then
    log "WRN UNKNOWN: cannot read the applied manifest"
    exit 0
fi
if [ -d "$SCAN_LOCK" ] || [ "$(path_id "$MANIFEST")" != "$before" ]; then
    log "WRN UNKNOWN: certificate state changed during verification"
    exit 0
fi
if [ "$((invalid + missing + mismatch))" -ne 0 ]; then
    log "ERR $target: $invalid invalid entries, $missing missing, $mismatch changed or unreadable."
    exit 1
fi
log "INF $target visible to $views; $ok custom CA(s) verified."
