#!/system/bin/sh
if [ "${KSU:-}" = true ] && [ "$(getprop ro.build.version.sdk)" -le 33 ]; then
    set -- boot
    . "${0%/*}/apply.sh"
fi
