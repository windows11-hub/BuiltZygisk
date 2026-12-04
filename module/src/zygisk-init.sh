#!/system/bin/sh

MODDIR=${0%/*}
if [ "$ZYGISK_ENABLED" ]; then
  exit 0
fi

cd "$MODDIR"

TMP_PATH=@WORK_DIRECTORY@

# The work directory has to be traversable by uid 1000: a late-injected system_server
# dlopens the library and connects to the control socket in its own context, and that is a
# DAC check which no SELinux setting relaxes. Hence system:system ownership and 0550 so only
# root (via CAP_DAC_OVERRIDE) and system may traverse or list it.
create_sys_perm() {
  mkdir -p "$1"
  chmod 0550 "$1"
  chcon u:object_r:system_file:s0 "$1"
  chown system:system "$1"
}

# Install a library without disturbing the copy a running process may already have mapped.
# Writing in place would either fail with ETXTBSY or mutate a mapped file, renaming over it
# publishes the new inode and leaves existing mappings on the old one, which is released
# when the last of those processes exits.
install_lib() {
  src="$1"
  dst="$2"
  [ -f "$src" ] || return 0
  create_sys_perm "${dst%/*}"
  cp -f "$src" "$dst.new" || return 1
  chmod 0644 "$dst.new"
  chcon u:object_r:system_file:s0 "$dst.new"
  chown system:system "$dst.new"
  mv -f "$dst.new" "$dst"
}

# The work directory is deliberately not wiped. On a late load or a soft reboot a monitor
# from the previous root session may still own the control socket here, and removing it
# would leave that monitor unreachable while injected processes keep running. A stale
# socket from a dead monitor is unlinked by the next monitor when it binds.
create_sys_perm "$TMP_PATH"

install_lib "$MODDIR/lib64/libzygisk.so" "$TMP_PATH/lib64/libzygisk.so"
install_lib "$MODDIR/lib/libzygisk.so" "$TMP_PATH/lib/libzygisk.so"

[ "$DEBUG" = true ] && export RUST_BACKTRACE=1

if [ -f "$MODDIR/bin/zygisk-ptrace64" ]; then
  TRACER="$MODDIR/bin/zygisk-ptrace64"
elif [ -f "$MODDIR/bin/zygisk-ptrace32" ]; then
  TRACER="$MODDIR/bin/zygisk-ptrace32"
else
  log -p e -t "zygisk-sh" "No tracer binary found in $MODDIR/bin"
  exit 1
fi

# Unconditional: the monitor enforces the single-owner invariant itself and a redundant
# one exits immediately, so neither this script nor a soft reboot has to probe for it.
"$TRACER" monitor </dev/null >/dev/null 2>&1 &

# Wait until the monitor has bound its control socket before returning. Without this
# handshake, a fast soft reboot can fork zygote before the backgrounded monitor is even
# listening and miss injection entirely.
"$TRACER" ctl wait </dev/null >/dev/null 2>&1 || true

# Arm the monitor unconditionally.
#
# The monitor seizes init in SigChldHandler::Init(), so the zygote *spawn* path is live as
# soon as it starts. What rearm adds is the other half: ZygoteAbiManager::rearm() starts
# zygiskd (the daemon that serves modules to the injected loader) and attaches any zygote
# and system_server that are already running. Without it the monitor traces init but has no
# daemon behind it, so a zygote it does catch has nothing to load.
#
# post-mount.sh used to be the only caller, and it gated on a live zygote. A soft reboot
# breaks that: `ksud soft-reboot` stops zygote before replaying the boot stages, so
# post-mount.sh ran with no zygote to find, skipped arming, and the zygote that came back a
# moment later was spawned with no daemon behind the monitor -- injection lost until a full
# reboot. Arming here makes the bootstrap self-sufficient.
#
# Rearm is idempotent and safe on a cold boot: it starts the daemon and reports "no running
# zygote, nothing to attach", leaving the spawn path to catch the next one.
"$TRACER" ctl rearm </dev/null >/dev/null 2>&1 || true
