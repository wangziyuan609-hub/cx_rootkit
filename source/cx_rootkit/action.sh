#!/system/bin/sh
# cx_rootkit action.sh — run from KernelSU Manager's module "execute" button,
# or: sh /data/adb/modules/cx_rootkit/action.sh
# Re-applies the idempotent auto configuration (also re-tries missing APKs).

MODDIR=${0%/*}
exec sh "$MODDIR/scripts/configure.sh"
