#!/system/bin/sh
# shellcheck disable=SC2034,SC1091

SKIPUNZIP=1

BASE_DIR=/data/adb/trust_my_certs

ui_print "- Extracting verify.sh"
unzip -o "$ZIPFILE" 'verify.sh' -d "$TMPDIR" >&2 || abort "Unable to extract verify.sh"
[ -f "$TMPDIR/verify.sh" ] || abort "Missing verify.sh"

. "$TMPDIR/verify.sh"

# Verify every required file before writing to the live configuration directory.
do_extract false "$ZIPFILE" 'customize.sh' "$TMPDIR"
do_extract false "$ZIPFILE" 'verify.sh' "$TMPDIR"
do_extract false "$ZIPFILE" 'LICENSE' "$TMPDIR"
do_extract false "$ZIPFILE" 'README.md' "$TMPDIR"
CONFIG_STAGE="$TMPDIR/trust_my_certs_config"
mkdir "$CONFIG_STAGE" || abort "Cannot create configuration staging directory"
do_extract true "$ZIPFILE" 'data/config.sh' "$CONFIG_STAGE"
sh -n "$CONFIG_STAGE/config.sh" || abort "Invalid default configuration syntax"

case "${ARCH:-}" in
    arm|arm64|x86) certprep_abi=$ARCH ;;
    x64|x86_64) certprep_abi=x86_64 ;;
    *)
        device_abi=$(getprop ro.product.cpu.abi)
        case "$device_abi" in
            armeabi-v7a) certprep_abi=arm ;;
            arm64-v8a) certprep_abi=arm64 ;;
            x86|x86_64) certprep_abi=$device_abi ;;
            *) abort "No certificate importer is available for this Android ABI" ;;
        esac
        ;;
esac

extract module.prop
extract post-fs-data.sh
extract post-mount.sh
extract service.sh
extract action.sh
extract apply.sh
extract runtime.sh
mkdir -p "$MODPATH/bin" || abort "Cannot create module binary directory"
extract "bin/certprep-$certprep_abi" bin certprep

set_perm_recursive "$MODPATH" 0 0 0755 0644 || abort "Cannot set module permissions"
set_perm "$MODPATH/bin/certprep" 0 0 0755 || abort "Cannot make the certificate importer executable"
[ -x "$MODPATH/bin/certprep" ] || abort "Certificate importer is not executable"

if [ -L "$BASE_DIR" ] || { [ -e "$BASE_DIR" ] && [ ! -d "$BASE_DIR" ]; }; then
    abort "Expected a real configuration directory at $BASE_DIR"
fi
if [ -L "$BASE_DIR/config.sh" ] || { [ -e "$BASE_DIR/config.sh" ] && [ ! -f "$BASE_DIR/config.sh" ]; }; then
    abort "Expected a regular configuration file at $BASE_DIR/config.sh"
fi

if [ -d "$BASE_DIR" ]; then
    BACKUP_DIR=$(mktemp -d "${BASE_DIR}_bak_$(date '+%Y%m%d_%H%M%S')_XXXXXX") || abort "Cannot create configuration backup"
    backup_user_state() {
        for entry in "$BASE_DIR/"* "$BASE_DIR/".*; do
            case "${entry##*/}" in .|..|run|log) continue ;; esac
            [ -e "$entry" ] || [ -L "$entry" ] || continue
            cp -a "$entry" "$BACKUP_DIR/" || return 1
        done
    }
    if ! backup_user_state || ! chmod 0700 "$BACKUP_DIR"; then
        rm -rf "$BACKUP_DIR"
        abort "Configuration backup failed; existing configuration kept"
    fi
    ui_print "- Configuration backed up to: $BACKUP_DIR"
else
    mkdir -m 0700 "$BASE_DIR" || abort "Cannot create configuration directory"
fi

if ! chown 0:0 "$BASE_DIR" || ! chmod 0700 "$BASE_DIR"; then
    abort "Cannot secure the configuration directory"
fi

# Publish the verified default with a same-filesystem rename. Do not touch user certificates.
NEW_CONFIG=$(mktemp "$BASE_DIR/.config.XXXXXX") || abort "Cannot stage configuration replacement"
if ! cp "$CONFIG_STAGE/config.sh" "$NEW_CONFIG" ||
   ! chown 0:0 "$NEW_CONFIG" || ! chmod 0600 "$NEW_CONFIG" ||
   ! mv -f "$NEW_CONFIG" "$BASE_DIR/config.sh"; then
    rm -f "$NEW_CONFIG"
    abort "Cannot install the default configuration; existing configuration kept"
fi
