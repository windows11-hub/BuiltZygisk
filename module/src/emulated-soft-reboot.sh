#!/system/bin/sh

MODDIR=${0%/*}

if [ -f "$MODDIR/bin/zygisk-ptrace64" ]; then
  TRACER="$MODDIR/bin/zygisk-ptrace64"
elif [ -f "$MODDIR/bin/zygisk-ptrace32" ]; then
  TRACER="$MODDIR/bin/zygisk-ptrace32"
else
  exit 0
fi

# Only one process may trace init, so the monitor that the replayed post-fs-data starts
# cannot seize it until this one is gone. Releasing the control socket is not enough: the
# ptrace attachment outlives it until the process dies, which is also when the daemon
# follows through PR_SET_PDEATHSIG.
if "$TRACER" ctl exit >/dev/null 2>&1; then
  waited=0
  while [ "$(pidof "${TRACER##*/}")" ] && [ "$waited" -lt 10 ]; do
    sleep 1
    waited=$((waited + 1))
  done
fi

# Bring a monitor back and arm it before returning.
#
# The old monitor owned the ptrace attachment on init and the control socket, and it is
# gone now. Whatever replays the boot stages afterwards may not arm a new one: the soft
# reboot stops zygote first, so post-mount.sh runs with no zygote to find. Starting and
# arming here means the zygote that this soft reboot is about to restart is already
# covered, instead of relying on a later stage that can no longer see it.
#
# A soft reboot is not guaranteed to replay the boot stages at all, and the monitor is
# what holds the injection, so this is the one place that must not depend on them.
. "$MODDIR/zygisk-init.sh" </dev/null >/dev/null 2>&1 || true
