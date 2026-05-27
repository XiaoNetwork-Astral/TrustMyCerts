#!/system/bin/sh
# shellcheck disable=SC1090

APEX_CONSCRYPT_DIR=/apex/com.android.conscrypt/cacerts
BASE_DIR=/data/adb/trust_my_certs
DEFAULT_CONTEXT=u:object_r:system_security_cacerts_file:s0
LOG_DIR="$BASE_DIR/log"
SYSTEM_CERT_DIR=/system/etc/security/cacerts
TMP_CERT_DIR="$BASE_DIR/run/cacerts"
USER_CONFIG="$BASE_DIR/config.sh"

CUSTOM_CERT_DIR="$BASE_DIR/cert"
LOG_RETENTION=5

[ -f "$USER_CONFIG" ] && . "$USER_CONFIG"
case "$LOG_RETENTION" in
    ''|*[!0-9]*) LOG_RETENTION=5 ;;
esac
[ "$LOG_RETENTION" -lt 1 ] && LOG_RETENTION=1

mkdir -p "$LOG_DIR"
LOG_FILE="$LOG_DIR/post-fs-data.$(date '+%Y%m%d-%H%M%S').log"
: > "$LOG_FILE"

find "$LOG_DIR" -maxdepth 1 -type f -name 'post-fs-data.*.log' 2>/dev/null \
| sort -r \
| awk -v keep="$LOG_RETENTION" 'NR > keep' \
| while IFS= read -r old; do
    rm -f "$old"
done

info() { echo "$(date -u '+%Y-%m-%dT%H:%M:%SZ') INF $*" >> "$LOG_FILE"; }
warn() { echo "$(date -u '+%Y-%m-%dT%H:%M:%SZ') WRN $*" >> "$LOG_FILE"; }
err() { echo "$(date -u '+%Y-%m-%dT%H:%M:%SZ') ERR $*" >> "$LOG_FILE"; }

API=$(getprop ro.build.version.sdk)
info "boot: API=$API"

rm -rf "$TMP_CERT_DIR"
if ! mkdir -p "$TMP_CERT_DIR"; then
    err "cannot create $TMP_CERT_DIR, abort"
    exit 0
fi

if [ "${API:-100}" -le 33 ]; then
    SOURCE_DIR="$SYSTEM_CERT_DIR"
else
    SOURCE_DIR="$APEX_CONSCRYPT_DIR"
fi

if [ -d "$SOURCE_DIR" ]; then
    count=0
    for f in "$SOURCE_DIR"/*; do
        [ -f "$f" ] || continue
        cp -f "$f" "$TMP_CERT_DIR/" && count=$((count + 1))
    done
    info "backing up $count cert(s) from $SOURCE_DIR"
else
    warn "$SOURCE_DIR missing, starting from empty pool"
fi

if [ -d "$CUSTOM_CERT_DIR" ]; then
    count=0
    for f in "$CUSTOM_CERT_DIR"/*; do
        [ -f "$f" ] || continue
        cp -f "$f" "$TMP_CERT_DIR/" && count=$((count + 1))
    done
    info "injecting $count cert(s) from $CUSTOM_CERT_DIR"
else
    if ! mkdir -p "$CUSTOM_CERT_DIR"; then
        err "cannot create $CUSTOM_CERT_DIR, abort"
        exit 0
    fi
    warn "$CUSTOM_CERT_DIR missing, recreated, please add your custom certs and then reboot your device"
fi

src_context=$(stat -c '%C' "$SOURCE_DIR" 2>/dev/null)
case "$src_context" in
    u:object_r:*) context="$src_context" ;;
    *) context="$DEFAULT_CONTEXT" ;;
esac

chown -R 0:0 "$TMP_CERT_DIR"
chmod 0755 "$TMP_CERT_DIR"
find "$TMP_CERT_DIR" -type f -exec chmod 0644 {} +
if [ "$(getenforce)" = "Enforcing" ]; then
    if ! chcon -R "$context" "$TMP_CERT_DIR" 2>>"$LOG_FILE"; then
        chcon -R "$DEFAULT_CONTEXT" "$TMP_CERT_DIR" 2>>"$LOG_FILE"
    fi
fi
info "context=$context"

if [ "$API" -le 33 ]; then
    if ! mount -t tmpfs tmpfs "$SYSTEM_CERT_DIR"; then
        err "tmpfs mount on $SYSTEM_CERT_DIR failed, abort"
        exit 0
    fi
    for f in "$TMP_CERT_DIR"/*; do
        [ -f "$f" ] || continue
        cp -f "$f" "$SYSTEM_CERT_DIR/"
    done
    chown -R 0:0 "$SYSTEM_CERT_DIR"
    chmod 0755 "$SYSTEM_CERT_DIR"
    find "$SYSTEM_CERT_DIR" -type f -exec chmod 0644 {} +
    if [ "$(getenforce)" = "Enforcing" ]; then
        if ! chcon -R "$context" "$SYSTEM_CERT_DIR" 2>>"$LOG_FILE"; then
            chcon -R "$DEFAULT_CONTEXT" "$SYSTEM_CERT_DIR" 2>>"$LOG_FILE"
        fi
    fi
    info "tmpfs mount on $SYSTEM_CERT_DIR successed"
else
    apex_versioned=
    for d in /apex/com.android.conscrypt@*; do
        [ -d "$d/cacerts" ] || continue
        apex_versioned="$d/cacerts"
        break
    done
    
    if ! mount -o bind "$TMP_CERT_DIR" "$APEX_CONSCRYPT_DIR"; then
        err "bind mount on $APEX_CONSCRYPT_DIR failed, abort"
        exit 0
    else
        info "bind mount on $APEX_CONSCRYPT_DIR successed"
    fi
    
    if [ -n "$apex_versioned" ]; then
        if ! mount -o bind "$TMP_CERT_DIR" "$apex_versioned"; then
            warn "bind mount on $apex_versioned failed, there may be some issues"
        else
            info "bind mount on $apex_versioned successed"
        fi
    else
        warn "versioned apex path not found, skip"
    fi
fi

info "done"
