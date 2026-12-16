#!/system/bin/sh
# shellcheck disable=SC1090

set -u
umask 077

MODDIR=${0%/*}
mode=${1:-}
BASE_DIR=/data/adb/trust_my_certs
CUSTOM_CERT_DIR="$BASE_DIR/cert"
. "$MODDIR/runtime.sh"
DEFAULT_CONTEXT=u:object_r:system_security_cacerts_file:s0
LOG=

say() {
    if [ -n "$LOG" ]; then
        case "$*" in
            ERROR:*) log "ERR ${1#ERROR: }" ;;
            *) log "INF $*" ;;
        esac
    fi
    if [ "$mode" = reload ] || [ -z "$LOG" ]; then printf '%s\n' "$*"; fi
}
fail() { say "ERROR: $*"; exit 1; }

# Paths consumed by root may not cross writable or symlinked ancestors.
safe_dir() (
    case "$1" in /data/adb|/data/adb/*) ;; *) exit 1 ;; esac
    set -f
    IFS=/
    # shellcheck disable=SC2086
    set -- ${1#/data/adb}
    path=/data/adb
    [ -d "$path" ] && [ ! -L "$path" ] || exit 1
    [ "$(stat -c '%u:%a' "$path")" = 0:700 ] || exit 1
    for part do
        case "$part" in '') continue ;; .|..) exit 1 ;; esac
        path="$path/$part"
        [ -d "$path" ] && [ ! -L "$path" ] || exit 1
        attrs=$(stat -c '%u:%a' "$path") || exit 1
        case "$attrs" in 0:[0-7][0-7][0-7]|0:[0-7][0-7][0-7][0-7]) ;; *) exit 1 ;; esac
        perms=${attrs#*:}
        [ "$((0$perms & 022))" -eq 0 ] || exit 1
    done
)
secure_child() {
    if [ ! -e "$1" ] && [ ! -L "$1" ]; then mkdir -m 0700 "$1" || return 1; fi
    safe_dir "$1"
}

case "$mode" in boot|reload) ;; *) exit 2 ;; esac
secure_child "$BASE_DIR" || fail "Unsafe module data directory."
if [ -e "$BASE_DIR/config.sh" ] || [ -L "$BASE_DIR/config.sh" ]; then
    [ -f "$BASE_DIR/config.sh" ] && [ ! -L "$BASE_DIR/config.sh" ] ||
        fail "Unsafe config file."
    attrs=$(stat -c '%u:%a' "$BASE_DIR/config.sh") || fail "Cannot inspect config."
    case "$attrs" in 0:600|0:640|0:644|0:400|0:440|0:444) ;; *) fail "Unsafe config permissions." ;; esac
    . "$BASE_DIR/config.sh" || fail "Cannot read config."
fi
secure_child "$BASE_DIR/log" || fail "Unsafe log directory."
case "$mode:${0##*/}" in
    reload:*) event=reload ;;
    boot:post-mount.sh) event=post-mount ;;
    *) event=post-fs-data ;;
esac
open_log "$event" || fail "Cannot open log."
secure_child "$BASE_DIR/run" || fail "Unsafe runtime directory."
bootid=$(cat /proc/sys/kernel/random/boot_id) || fail "Cannot identify this boot."
case "$bootid" in ''|*[!0-9a-f-]*) fail "Invalid boot ID." ;; esac
work="$BASE_DIR/run/$bootid"
secure_child "$work" || fail "Unsafe boot state directory."
# Scope the actual lock to this kernel boot. A stale lock cannot block the next boot.
lock="$work/lock"
mkdir "$lock" || fail "Another certificate update is running; if interrupted, reboot."
stage=
mounted_primary=
mounted_alias=
prior_manifest=
cleanup() {
    if [ -n "$prior_manifest" ] && [ "$(path_id "$active")" = "$prior_manifest" ]; then
        rollback_entries
    fi
    if [ -n "$mounted_alias" ]; then undo_bind "$mounted_alias" || say "ERROR: Alias rollback failed; reboot."; fi
    if [ -n "$mounted_primary" ]; then undo_bind "$mounted_primary" || say "ERROR: Mount rollback failed; reboot."; fi
    [ -z "$stage" ] || rm -rf "$stage"
    rmdir "$lock"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

if [ "$mode" = boot ]; then
    for previous in "$BASE_DIR/run/"????????-????-????-????-????????????; do
        [ "$previous" != "$work" ] && [ -d "$previous" ] && [ ! -L "$previous" ] || continue
        rm -rf "$previous"
    done
fi

api=$(getprop ro.build.version.sdk)
case "$api" in ''|*[!0-9]*) fail "Unknown Android API." ;; esac
[ -r /proc/self/mountinfo ] || fail "Cannot inspect ownership of CA mounts."
target=$(select_store "$api") || fail "Cannot access the system CA directory; no mount changed."
if [ "$CUSTOM_CERT_DIR" = "$BASE_DIR/cert" ]; then secure_child "$CUSTOM_CERT_DIR" || fail "Unsafe input."; fi
safe_dir "$CUSTOM_CERT_DIR" || fail "The CA input and all ancestors must be root-owned, non-writable by others and not symlinks."
stage=$(mktemp -d "$work/stage.XXXXXXXX") || fail "Cannot create staging directory."
mkdir "$stage/cacerts" "$stage/backup" || fail "Cannot prepare staging."
live="$work/live"
stock="$work/stock"
active="$work/applied"
# Reject stacked or nested mounts, including individual CAs owned by other modules.
mount_layout() {
    awk -v p="$1" -v expected="$2" '
        $5 == p { count++ }
        index($5, p "/") == 1 { nested = 1 }
        END { exit (nested || count + 0 != expected) }
    ' /proc/self/mountinfo
}
undo_bind() {
    same_dir "$1" "$live" && mount_layout "$1" 1 && umount "$1"
}
label_store() {
    chmod 0755 "$1" && find "$1" -maxdepth 1 -type f -exec chmod 0644 {} + || return 1
    if [ -n "$context" ]; then
        chcon -R "$context" "$1" || return 1
    fi
}
system_pid() { pidof system_server | awk '{print $1}'; }
verify_view() {
    pid=$(system_pid)
    case "$pid" in ''|*[!0-9]*) return 1 ;; esac
    same_dir "/proc/$pid/root$target" "$live"
}
apply_in_place() {
    # Do not rebind mounts on hot reload: existing views can keep the same directory.
    # Back up every affected file before editing; rollback touches only these CA entries.
    : > "$stage/affected" || return 1
    for list in "$active" "$stage/manifest"; do
        [ -f "$list" ] || return 1
        awk '{print $2}' "$list" >> "$stage/affected" || return 1
    done
    sort -u "$stage/affected" > "$stage/changes" || return 1
    while IFS= read -r name; do
        case "$name" in ''|*[!0-9a-f.]*) return 1 ;; esac
        if [ -e "$live/$name" ]; then
            # A hard link preserves the existing SELinux label for rollback.
            ln "$live/$name" "$stage/backup/$name" || return 1
        fi
    done < "$stage/changes"
    prior_manifest=$(path_id "$active") || return 1
    changed=0
    while IFS= read -r name; do
        if [ -f "$stage/cacerts/$name" ]; then
            mv -f "$stage/cacerts/$name" "$live/$name" || { changed=1; break; }
        else
            rm -f "$live/$name" || { changed=1; break; }
        fi
    done < "$stage/changes"
    if [ "$changed" = 0 ] && mv -f "$stage/manifest" "$active"; then
        prior_manifest=
        return 0
    fi
    return 1
}

rollback_entries() {
    while IFS= read -r name; do
        if [ -e "$stage/backup/$name" ]; then
            mv -f "$stage/backup/$name" "$live/$name" || say "ERROR: Cannot restore prior certificate; reboot."
        else
            rm -f "$live/$name" || say "ERROR: Cannot remove new certificate; reboot."
        fi
    done < "$stage/changes"
}

if [ -f "$active" ]; then
    same_dir "$target" "$live" && mount_layout "$target" 1 ||
        fail "This view does not own the CA mount; keep existing mounts and reboot."
    baseline="$stock"
else
    baseline="$target"
fi
baseline_id=$(path_id "$baseline") || fail "Cannot identify the original certificate directory."
# A private stock snapshot need not carry the original SELinux label.
# Read the actual CA view instead. Magisk BusyBox requires -Z for stat %C.
if [ "$(getenforce)" = Enforcing ]; then
    context=$(stat -Z -c '%C' "$target" 2>/dev/null) || context=
    case "$context" in
        u:object_r:*:s0*) ;;
        *) context=$(/system/bin/ls -Zd "$target" 2>/dev/null | awk '{print $1}') ;;
    esac
    case "$context" in u:object_r:*:s0*) ;; *) context=$DEFAULT_CONTEXT ;; esac
else
    context=
fi
if ! system_count=$("$MODDIR/bin/certprep" "$baseline" "$CUSTOM_CERT_DIR" "$stage/cacerts" "$stage/manifest" 2>&1); then
    fail "Cannot prepare CA files: ${system_count:-certprep failed}. Store unchanged."
fi
case "$system_count" in ''|*[!0-9]*) fail "Cannot determine system CA count." ;; esac
custom_count=$(awk 'END {print NR}' "$stage/manifest") || fail "Cannot read candidate manifest."
counts="CAs: system=$system_count custom=$custom_count total=$((system_count + custom_count))"
if [ -f "$active" ]; then
    if [ "$mode" = reload ] && ! verify_view; then
        fail "System CA view could not be verified; keep existing mounts and reboot."
    fi
    label_store "$stage/cacerts" || fail "Cannot label candidate certificates."
    same_dir "$target" "$live" && mount_layout "$target" 1 ||
        fail "The CA mount changed during reload; leaving it unchanged."
    apply_in_place || fail "Cannot replace imported certificates."
else
    if ! mount_layout "$target" 0; then
        fail "Another mount already owns the CA directory; leaving it unchanged."
    fi
    alias=
    if [ "$target" = "$APEX_DIR" ]; then
        for alternate in /apex/com.android.conscrypt@*/cacerts; do
            same_dir "$target" "$alternate" || continue
            mount_layout "$alternate" 0 || fail "Another mount already owns the matching APEX CA directory."
            alias="$alternate"
            break
        done
    fi
    if [ "$mode" = reload ]; then
        pid=$(system_pid)
        case "$pid" in ''|*[!0-9]*) fail "No system process view; reboot to apply." ;; esac
        here=$(readlink /proc/self/ns/mnt) && there=$(readlink "/proc/$pid/ns/mnt") &&
            [ -n "$here" ] && [ "$here" = "$there" ] ||
            fail "First mount requires a reboot on this Android mount layout."
    fi
    # Save the original pool exactly once before mounting it elsewhere.
    mkdir "$stage/stock" || fail "Cannot stage stock pool."
    cp -pR "$target/." "$stage/stock/" || fail "Cannot snapshot the original CA pool."
    [ ! -e "$stock" ] || rm -rf "$stock"
    [ ! -e "$live" ] || rm -rf "$live"
    mv "$stage/stock" "$stock" && label_store "$stage/cacerts" &&
        mv "$stage/cacerts" "$live" || fail "Cannot finish staging."
    if ! mount_layout "$target" 0 || [ "$(path_id "$target")" != "$baseline_id" ]; then
        fail "The original CA view changed during preparation; leaving it unchanged."
    fi
    mount -o bind "$live" "$target" || fail "Cannot mount the candidate store."
    mounted_primary="$target"
    if [ -n "$alias" ] && ! same_dir "$alias" "$live"; then
        if ! mount_layout "$alias" 0 || [ "$(path_id "$alias")" != "$baseline_id" ]; then
            fail "The APEX CA alias changed during preparation."
        fi
        mount -o bind "$live" "$alias" || fail "Cannot mount the matching APEX alias."
        mounted_alias="$alias"
    fi
    if [ "$mode" = reload ] && ! verify_view; then fail "New system view could not be verified; reboot to apply."; fi
    mv -f "$stage/manifest" "$active" || fail "Cannot record the applied certificate list."
    mounted_primary=
    mounted_alias=
fi
if [ "$mode" = reload ]; then
    say "OK: Reloaded $target; $counts. Reopen affected apps."
else
    say "OK: Mounted $target; $counts."
fi
