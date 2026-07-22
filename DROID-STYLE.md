# Droid-style SELinux compatibility branch

This branch follows the working Droidspaces pattern observed on the target
Samsung Note20 Ultra ROM:

- Android remains globally SELinux Enforcing.
- `msd_daemon` is an isolated permissive domain during bring-up.
- The daemon binary is relabeled `msd_daemon_exec` before launch.
- Magisk transitions the daemon with `runcon`.
- The daemon starts only after `sys.boot_completed=1` plus a five-second delay.
- USB gadget restoration is not attempted from `post-fs-data.sh`.
- KernelSU's duplicate live policy injection is removed.
- Automount is disabled unless both `automount.conf` and the explicit
  `/data/adb/Usbmanagement/enable_automount` marker exist.
- A stale `gadget_backup/dirty` state blocks daemon startup unless the explicit
  `/data/adb/Usbmanagement/allow_dirty_restore` marker is created after review.
- The daemon requires global Enforcing and verifies it is running as
  `u:r:msd_daemon:s0`.

The first test should enable the module with no automount marker, reboot, verify
Android starts, and inspect AVCs before attaching any image.

## App socket access

The daemon domain carries `mlstrustedsubject` so per-app MCS categories do not block the Android app from connecting to the abstract `@msdd` Unix socket. The app domain still remains fully enforcing.
