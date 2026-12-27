#!/bin/bash
# The machine's updates (tcm KAT-688 FR5). way-in-update.service runs it two minutes after each
# start and each night, and again ten minutes later whenever it ends with an error.
set -euo pipefail

# The file that Ubuntu makes when an update asks for a restart.
restart_wanted=${1:-/run/reboot-required}

# Or waits for this update to end (may-run.sh).
a_release_runs() { pgrep -x Runner.Worker > /dev/null; }

# Somebody is connected, or a release runs. When nobody can say, somebody is.
busy() {
  local who
  who=$(ss -Hnt state established '( sport = :22 )') || return 0
  [ -n "$who" ] || a_release_runs
}

wait_for_them() {
  echo "Somebody is connected, or a release runs: again in ten minutes."
  exit 75
}

if busy; then wait_for_them; fi

export DEBIAN_FRONTEND=noninteractive
export GNUTLS_SYSTEM_PRIORITY_FILE=/opt/way-in/gnutls.conf
# Without the second word a list that didn't come is only a warning, and nobody reads those.
apt-get -qq -o DPkg::Lock::Timeout=600 -o APT::Update::Error-Mode=any -o Acquire::Retries=3 update
unattended-upgrade

# One o'clock to five in the morning in Mexico City. Staging's machine sleeps then, and wakes
# with the update in place.
hour=$(date -u +%-H)
if [ -e "$restart_wanted" ] && [ "$hour" -ge 7 ] && [ "$hour" -lt 11 ]; then
  if busy; then wait_for_them; fi
  echo "An update asks for a restart, and nobody is here."
  systemctl reboot
  exit
fi

# GitHub's runner still has the libraries of before (needrestart.conf leaves it alone).
a_release_runs || systemctl try-restart way-in-runner.service
