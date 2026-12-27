#!/bin/bash
# Which of GitHub's jobs run here: those of the workflows in may-run.list, started by a person
# (tcm KAT-688 FR14). GitHub's runner asks this before a job's first step. A workflow can't set
# the three variables for itself, and in a called workflow they name the one a person started.
#
# What it can't do is judge what is in a workflow. Who can write to the repository is the limit
# there: a branch's own deploy.yml runs on staging's machine, as it may release to staging.

# Somebody who cancels a job sends these, and a script that died of one would have said nothing.
trap '' INT TERM HUP
set -uo pipefail

list=${1:-/opt/way-in/may-run.list}
updating=${2:-/run/way-in-update.lock}
yes=
asked="${GITHUB_EVENT_NAME:-an event without a name}, ${GITHUB_WORKFLOW_REF:-a workflow without a name}"

# After a no that only fails, GitHub's runner still runs each step that says `if: always()`. So a
# no ends its worker, which is the program that asks. Anything that goes wrong here is a no.
answer() {
  [ -z "$yes" ] || exit 0
  set +e  # the runner starts this by `bash -e`, and each line below has to have its turn
  local runs_here words
  runs_here=$(sed -n 's|^[^#]*/\.github/workflows/||p' "$list" 2>/dev/null | tr '\n' ' ')
  words="This machine takes no such job (${asked//[^[:print:]]/ }). Nothing of it was run. Only these run here, started by a person: ${runs_here:-none}"
  logger --tag may-run -- "$words"
  # The runner makes the job's error on GitHub's page of what its worker had printed.
  { echo "$words" > "/proc/$PPID/fd/1"; } 2>/dev/null
  kill -KILL "$PPID"
}
trap answer EXIT

[ "${GITHUB_EVENT_NAME-}" = workflow_dispatch ] || exit
while IFS= read -r one; do
  case $one in
    "$GITHUB_REPOSITORY"/*) ;;
    *) continue ;;
  esac
  case $one in
    # A star at the end of a line is any branch. A name ends where its line does.
    *'*') [[ $GITHUB_WORKFLOW_REF == "${one%\*}"?* && $GITHUB_WORKFLOW_REF != *$'\n'* ]] && yes=1 ;;
    *) [ "$GITHUB_WORKFLOW_REF" = "$one" ] && yes=1 ;;
  esac
done < "$list"
[ -n "$yes" ] || exit
trap - INT TERM HUP

# The runner takes one job and ends, and systemd starts it anew (way-in-runner.service). If a
# later version of it no longer does, a job may find what the last one left.
mkdir "$RUNTIME_DIRECTORY/had-a-job" 2>/dev/null ||
  echo "::warning::GitHub's runner wasn't started anew after its last job, and what that one left may still be here (the infrastructure repository's modules/way-in)."

# An update that is under way ends first (way-in-update.service holds this for as long as it
# runs). The other way round the update waits: it looks for the runner's worker.
if [ -e "$updating" ] && ! flock --shared --nonblock "$updating" true; then
  echo "The machine takes its updates. The job starts after them."
  flock --shared "$updating" true
fi
