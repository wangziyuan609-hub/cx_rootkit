#!/system/bin/sh
# cx_rootkit service.sh — KernelSU late_start service stage.
# Launch the idempotent auto-configuration in the background and return at once
# so boot is not delayed while waiting for Vector's daemon / Android boot.

MODDIR=${0%/*}
if [ -f "$MODDIR/scripts/configure.sh" ]; then
    sh "$MODDIR/scripts/configure.sh" >/dev/null 2>&1 &
fi
