#!/system/bin/sh
MODDIR="${0%/*}"
TAG="usbmassstorage"
DATA_DIR="/data/adb/Usbmanagement"
LOCK_FILE="/dev/usbms_svc_lock"
AUTOMOUNT_MARKER="$DATA_DIR/enable_automount"
DIRTY_RESTORE_MARKER="$DATA_DIR/allow_dirty_restore"

[ -f "$MODDIR/disable" ] && exit 0

set -C
if ! : > "$LOCK_FILE" 2>/dev/null; then
    echo "${TAG}: another instance already running, exiting" > /dev/kmsg
    exit 0
fi
set +C
trap 'rm -f "$LOCK_FILE"' EXIT
trap 'exit 0' INT TERM

for bb_path in /data/adb/ksu/bin/busybox /data/adb/ap/bin/busybox /data/adb/magisk/busybox; do
    [ -x "$bb_path" ] && export PATH="${bb_path%/*}:$PATH"
done

echo "${TAG}: service started (droid-style)" > /dev/kmsg

. "$MODDIR/common.sh"

if [ -z "$ABI" ]; then
    echo "${TAG}: ERROR - could not detect ABI" > /dev/kmsg
    exit 1
fi

if [ ! -f "$BIN" ]; then
    echo "${TAG}: ERROR - binary not found: $BIN" > /dev/kmsg
    exit 1
fi

# Do not touch USB configfs during Android's early boot.
while [ "$(getprop sys.boot_completed 2>/dev/null)" != "1" ]; do
    [ -f "$MODDIR/disable" ] && exit 0
    sleep 1
done
sleep 5

# Label the executable exactly like Droidspaces labels droidspacesd_exec.
if ! chcon u:object_r:msd_daemon_exec:s0 "$BIN" 2>/dev/null; then
    echo "${TAG}: ERROR - failed to label daemon as msd_daemon_exec" > /dev/kmsg
    exit 1
fi

BIN_CONTEXT="$(ls -Z "$BIN" 2>/dev/null | awk '{print $1}')"
case "$BIN_CONTEXT" in
    u:object_r:msd_daemon_exec:s0*) ;;
    *)
        echo "${TAG}: ERROR - unexpected daemon label: ${BIN_CONTEXT:-unknown}" > /dev/kmsg
        exit 1
        ;;
esac

# Refuse to replay a stale USB gadget backup unless explicitly authorized.
# This prevents a previous failed module run from changing configfs as soon as
# the new daemon starts.
if [ -f "$DATA_DIR/gadget_backup/dirty" ] && [ ! -f "$DIRTY_RESTORE_MARKER" ]; then
    echo "${TAG}: ERROR - dirty gadget backup found; create $DIRTY_RESTORE_MARKER after inspection" > /dev/kmsg
    exit 1
fi

# The daemon drops to system:system, so it needs traverse permission only.
chmod o+x /data/adb 2>/dev/null
mkdir -p "$DATA_DIR"

AUTOMOUNT_ARGS=""
if [ -f "$AUTOMOUNT_MARKER" ] && [ -f "$DATA_DIR/automount.conf" ]; then
    AUTOMOUNT_ARGS="--automount-config $DATA_DIR/automount.conf"
    echo "${TAG}: automount explicitly enabled" > /dev/kmsg
else
    echo "${TAG}: automount disabled for compatibility testing" > /dev/kmsg
fi

BACKOFF=1
while true; do
    [ -f "$MODDIR/disable" ] && break
    echo "${TAG}: launching daemon in msd_daemon domain (ABI=$ABI)" > /dev/kmsg
    # shellcheck disable=SC2086
    /system/bin/runcon u:r:msd_daemon:s0 "$BIN" daemon \
        --log-target logcat --log-level debug $AUTOMOUNT_ARGS &
    DAEMON_PID=$!

    sleep 5
    if kill -0 "$DAEMON_PID" 2>/dev/null; then
        DAEMON_CONTEXT="$(cat /proc/$DAEMON_PID/attr/current 2>/dev/null | tr -d '\000')"
        echo "${TAG}: daemon alive pid=$DAEMON_PID context=$DAEMON_CONTEXT" > /dev/kmsg
        echo "COUNT=0" > "$DATA_DIR/count.sh" 2>/dev/null
        wait "$DAEMON_PID"
        rc=$?
    else
        wait "$DAEMON_PID"
        rc=$?
    fi

    [ $rc -eq 0 ] && break
    echo "${TAG}: daemon exited ($rc), respawning in ${BACKOFF}s" > /dev/kmsg
    sleep "$BACKOFF"
    BACKOFF=$((BACKOFF * 2))
    [ "$BACKOFF" -gt 30 ] && BACKOFF=30
done
