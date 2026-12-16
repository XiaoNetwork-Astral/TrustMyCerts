#!/system/bin/sh
MODDIR=${0%/*}
# On KernelSU, the legacy trust directory must be read after the system overlay.
if [ "${KSU:-}" = true ] && [ "$(getprop ro.build.version.sdk)" -le 33 ]; then
    exit 0
fi
set -- boot
. "$MODDIR/apply.sh"
