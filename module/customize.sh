#!/system/bin/sh
# shellcheck disable=SC2034,SC1091

SKIPUNZIP=1

BASE_DIR=/data/adb/trust_my_certs

ui_print "- Extracting verify.sh"
unzip -o "$ZIPFILE" 'verify.sh' -d "$TMPDIR" >&2
if [ ! -f "$TMPDIR/verify.sh" ]; then
    ui_print "*********************************************************"
    ui_print "! Unable to extract verify.sh!"
    ui_print "! This zip may be corrupted, please try downloading again"
    abort    "*********************************************************"
fi

. "$TMPDIR/verify.sh"

do_extract false "$ZIPFILE" 'customize.sh' "$TMPDIR"
do_extract false "$ZIPFILE" 'verify.sh' "$TMPDIR"
do_extract false "$ZIPFILE" 'LICENSE' "$TMPDIR"
do_extract false "$ZIPFILE" 'README.md' "$TMPDIR"

if [ -d "$BASE_DIR" ]; then
    BACKUP_DIR="${BASE_DIR}_bak_$(date +%Y%m%d_%H%M%S)"
    ui_print "- Found existing config directory, backing up to: $BACKUP_DIR"
    cp -af "$BASE_DIR" "$BACKUP_DIR"
else
    mkdir -p "$BASE_DIR"
fi

do_extract true "$ZIPFILE" 'data/config.sh' "$BASE_DIR"

extract module.prop
extract post-fs-data.sh
extract boot-completed.sh

set_perm_recursive "$MODPATH" 0 0 0755 0644
set_perm_recursive "$BASE_DIR" 0 0 0755 0644

rm -rf "$MODPATH/data"
