#!/system/bin/sh
# shellcheck disable=SC1090

APEX_CONSCRYPT_DIR=/apex/com.android.conscrypt/cacerts
BASE_DIR=/data/adb/trust_my_certs
LOG_DIR="$BASE_DIR/log"
SYSTEM_CERT_DIR=/system/etc/security/cacerts
USER_CONFIG="$BASE_DIR/config.sh"

CUSTOM_CERT_DIR="$BASE_DIR/cert"
LOG_RETENTION=5

[ -f "$USER_CONFIG" ] && . "$USER_CONFIG"
case "$LOG_RETENTION" in
    ''|*[!0-9]*) LOG_RETENTION=5 ;;
esac
[ "$LOG_RETENTION" -lt 1 ] && LOG_RETENTION=1

mkdir -p "$LOG_DIR"
LOG_FILE="$LOG_DIR/boot-completed.$(date '+%Y%m%d-%H%M%S').log"
: > "$LOG_FILE"

find "$LOG_DIR" -maxdepth 1 -type f -name 'boot-completed.*.log' 2>/dev/null \
| sort -r \
| awk -v keep="$LOG_RETENTION" 'NR > keep' \
| while IFS= read -r old; do
    rm -f "$old"
done

info() { echo "$(date -u '+%Y-%m-%dT%H:%M:%SZ') INF $*" >> "$LOG_FILE"; }
warn() { echo "$(date -u '+%Y-%m-%dT%H:%M:%SZ') WRN $*" >> "$LOG_FILE"; }
err() { echo "$(date -u '+%Y-%m-%dT%H:%M:%SZ') ERR $*" >> "$LOG_FILE"; }

API=$(getprop ro.build.version.sdk)
API=${API:-100}

apex_versioned=""
if [ "$API" -le 33 ]; then
    TARGET="$SYSTEM_CERT_DIR"
else
    TARGET="$APEX_CONSCRYPT_DIR"
    for d in /apex/com.android.conscrypt@*; do
        [ -d "$d/cacerts" ] || continue
        apex_versioned="$d/cacerts"
        break
    done
fi

info "API=$API target=$TARGET"

sys_pid=$(pgrep -f system_server | head -n 1)
if [ -n "$sys_pid" ] && [ -f "/proc/$sys_pid/mounts" ]; then
    mounts_file="/proc/$sys_pid/mounts"
    info "checking mounts in system_server (pid $sys_pid)"
else
    mounts_file="/proc/mounts"
    warn "system_server mounts unreadable, using global mounts"
fi

mount_line=$(grep -F " $TARGET " "$mounts_file" | tail -n 1)
if [ -z "$mount_line" ]; then
    err "FAIL: $TARGET is not mounted"
    exit 0
else
    info "target mounted -> $mount_line"
fi

if [ -n "$apex_versioned" ]; then
    versioned_mount_line=$(grep -F " $apex_versioned " "$mounts_file" | tail -n 1)
    if [ -z "$versioned_mount_line" ]; then
        err "FAIL: versioned apex $apex_versioned is not mounted"
    else
        info "versioned apex mounted -> $versioned_mount_line"
    fi
fi

custom_count=0
miss_count=0
mismatch_count=0
if [ -d "$CUSTOM_CERT_DIR" ]; then
    for f in "$CUSTOM_CERT_DIR"/*; do
        [ -f "$f" ] || continue
        name=$(basename "$f")
        target="$TARGET/$name"
        if [ ! -f "$target" ]; then
            err "MISS: $name"
            miss_count=$((miss_count + 1))
            continue
        fi
        src_hash=$(sha256sum "$f" 2>/dev/null | awk '{print $1}')
        dst_hash=$(sha256sum "$target" 2>/dev/null | awk '{print $1}')
        if [ -n "$src_hash" ] && [ "$src_hash" = "$dst_hash" ]; then
            custom_count=$((custom_count + 1))
        else
            err "MISMATCH: $name (src=$src_hash dst=$dst_hash)"
            mismatch_count=$((mismatch_count + 1))
        fi
    done
fi
info "$custom_count ok, $miss_count missing, $mismatch_count mismatched"

total=$(find "$TARGET" -maxdepth 1 -type f 2>/dev/null | wc -l)
info "$total total cert(s) in $TARGET"
info "done"
