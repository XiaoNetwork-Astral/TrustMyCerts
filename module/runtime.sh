#!/system/bin/sh

LOG_RETENTION=5
SYSTEM_DIR=/system/etc/security/cacerts
APEX_DIR=/apex/com.android.conscrypt/cacerts

# Match Conscrypt's normal store choice without treating an I/O error as absence.
select_store() {
    selected="$SYSTEM_DIR"
    if [ "$1" -ge 34 ]; then
        selected=$("${0%/*}/bin/certprep" --select-store "$APEX_DIR" "$SYSTEM_DIR") || return 1
    fi
    [ -d "$selected" ] && printf '%s\n' "$selected"
}

path_id() { stat -L -c '%d:%i' "$1" 2>/dev/null; }
same_dir() {
    [ -d "$1" ] && [ -d "$2" ] &&
        first=$(path_id "$1") && second=$(path_id "$2") && [ "$first" = "$second" ]
}

open_log() {
    case "$LOG_RETENTION" in ''|*[!0-9]*) LOG_RETENTION=5 ;; esac
    [ "$LOG_RETENTION" -ge 1 ] 2>/dev/null || LOG_RETENTION=5
    stamp=$(date '+%Y%m%d-%H%M%S') || return 1
    prefix="$BASE_DIR/log/$1.$stamp"
    suffix=
    n=0
    # Never truncate an earlier run, even when two actions land in the same second.
    while ! (set -C; : > "$prefix$suffix.log") 2>/dev/null; do
        [ -e "$prefix$suffix.log" ] || [ -L "$prefix$suffix.log" ] || return 1
        n=$((n + 1))
        suffix=$(printf '_%03d' "$n")
    done
    LOG="$prefix$suffix.log"

    # Timestamp names sort oldest first. Keep this run even if the clock went back.
    set -- "$BASE_DIR/log/$1."*.log
    while [ "$#" -gt "$LOG_RETENTION" ]; do
        if [ "$1" = "$LOG" ]; then
            set -- "$@" "$1"
        else
            rm -f "$1"
        fi
        shift
    done
}

log() { printf '%s %s\n' "$(date -u '+%Y-%m-%dT%H:%M:%SZ')" "$*" >> "$LOG"; }
