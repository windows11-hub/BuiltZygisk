#!/system/bin/sh

# Runs after the metamodule has mounted the module set.
#
# This is where a boot arms a system that is already up. On a normal boot nothing is
# running yet, so it does nothing and the monitor injects zygote as init spawns it. When
# the system is already up -- a KernelSU late-load, a re-applied temp root -- this is the
# first moment at which the module set is both final and mounted, so it is where the
# running zygote and system_server get attached. A hot install re-runs no boot stage at
# all and is handled on its own by hotinstall.sh.

MODDIR=${0%/*}
if [ "$ZYGISK_ENABLED" ]; then
  exit 0
fi

if [ -f "$MODDIR/bin/zygisk-ptrace64" ]; then
  TRACER="$MODDIR/bin/zygisk-ptrace64"
elif [ -f "$MODDIR/bin/zygisk-ptrace32" ]; then
  TRACER="$MODDIR/bin/zygisk-ptrace32"
else
  log -p e -t "zygisk-sh" "No tracer binary found in $MODDIR/bin"
  exit 1
fi

# Do not gate on a live zygote.
#
# This used to `exit 0` when neither zygote64 nor zygote was up, on the assumption that a
# missing zygote means a cold boot where the monitor catches the spawn itself. `ksud
# soft-reboot` breaks that assumption: it stops zygote before replaying the boot stages, so
# this script runs in the window where zygote is gone but about to come back, exits without
# arming, and the returning zygote is spawned by an init nobody is tracing. Injection is
# then lost until a full reboot.
#
# Both ABI names are still checked, but only to pick the log message. The monitor works out
# which ABIs to attach once it is asked, and rearm is idempotent: with a zygote up it
# attaches it, and with none up it starts the daemon and lets the spawn path catch the next
# one.
if [ -n "$(pidof zygote64)$(pidof zygote)" ]; then
  log -p i -t "zygisk-sh" "post-mount: system already running, arming NyaZygisk"
else
  log -p i -t "zygisk-sh" "post-mount: no zygote yet, arming NyaZygisk for the next spawn"
fi

# The monitor seizes init, refreshes the daemon's module snapshot and attaches whatever is
# up and not yet injected. It is idempotent, so running it on every boot costs nothing.
if ! "$TRACER" ctl rearm; then
  log -p e -t "zygisk-sh" "post-mount: no monitor answered, injection not armed"
  exit 1
fi
