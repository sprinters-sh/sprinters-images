#!/bin/bash
# shellcheck disable=SC2155

if [[ -z "$JITCONFIG" ]]; then
  echo "Error: Missing JITCONFIG"
  exit 1
fi
readonly jit_config=$JITCONFIG
unset JITCONFIG
# A secret, which would otherwise end up in the log of the job, as job-started.sh prints all variables
readonly cache_access_url=${CACHE_ACCESS_URL:-}
unset CACHE_ACCESS_URL

# In the background, as the runner would otherwise wait for it, up to a second and longer while Sprinters is unreachable
/publish-event.sh runner-boot &

# Prefix text with timestamp (Example: 2024-11-19 08:08:03 My command output)
timestamp() {
  echo "$(date -u -Iseconds | tr 'T' ' ' | cut -d'+' -f1)" "$@"
}

# Run command with optional output suppression
run_quiet() {
  if [ -n "${QUIET}" ]; then
    "$@" >/dev/null 2>&1
  else
    "$@"
  fi
}

cleanup_and_exit() {
  # Exiting below would otherwise run this again, and publish the event twice
  trap - SIGTERM SIGINT EXIT
  timestamp "Shutting down ..."
  # With the usage, as job-completed is never published when the runner crashes, e.g. because the disk is full.
  # With a time limit, as Sprinters reruns jobs of reclaimed spot instances once it gets this event.
  /publish-event.sh runner-shutdown "$(timeout 3 /usage.sh event)"
  exit 1
}
trap cleanup_and_exit SIGINT EXIT

# The VM writes the Unix time at which its platform reclaims it (e.g. a spot instance) to this file, and then sends
# SIGTERM, well before the SIGTERM of the actual shutdown
readonly reclaim_deadline_file=${SPRINTERS_RECLAIM_DEADLINE_FILE:-/run/vm/reclaim-deadline}
# How long before the deadline the runner is stopped if its job hasn't finished by then: it takes about 20 seconds to
# cancel the job, upload its logs and report it to GitHub
readonly reclaim_cutoff_seconds=30
reclaim_handled=false
runner_pid=""
runner_stopping=false

handle_sigterm() {
  if [ "$runner_stopping" = "true" ]; then
    timestamp "Still stopping the runner ..."
  elif [ "$reclaim_handled" = "false" ] && [ -f "$reclaim_deadline_file" ]; then
    reclaim_handled=true
    handle_reclaim
  else
    cleanup_and_exit
  fi
}
trap handle_sigterm SIGTERM

# Returns 0 explicitly, as return otherwise returns the status of whatever the signal interrupted
handle_reclaim() {
  local deadline
  deadline=$(cat "$reclaim_deadline_file")
  if ! [[ "$deadline" =~ ^[0-9]+$ ]]; then
    timestamp "Ignoring invalid reclaim deadline: $deadline"
    return 0
  fi
  timestamp "This VM will be reclaimed at $(date -u -d "@$deadline" '+%Y-%m-%d %H:%M:%S')"

  # A job stopped by us looks like any other failed job, so only stop it if Sprinters knows why, as it otherwise
  # wouldn't rerun it. If it doesn't, it finds out itself that the VM is gone.
  if [ -z "$SPRINTERS_RUNNER_WEBHOOK" ] || ! /publish-event.sh runner-reclaim; then
    timestamp "Sprinters doesn't know that this VM will be reclaimed -> not stopping the runner early"
    return 0
  fi

  local seconds=$((deadline - reclaim_cutoff_seconds - $(date +%s)))
  timestamp "Stopping the runner in $((seconds > 0 ? seconds : 0))s unless its job finishes before"
  (sleep $((seconds > 0 ? seconds : 0)); kill -USR1 $$) &
}

stop_runner() {
  if [ -z "$runner_pid" ]; then
    cleanup_and_exit
  fi
  timestamp "Stopping the runner ..."
  runner_stopping=true
  kill -TERM "$runner_pid" 2>/dev/null || true
}
trap stop_runner SIGUSR1
set -e

# Load and export environment variables
set -o allexport && source /etc/environment && set +o allexport

readonly privileged=$( [ -b /dev/loop0 ] && echo "true" || echo "false" )
if [ "$privileged" = "true" ]; then
  timestamp "Starting dockerd async ..."
  /start-docker.sh &
else
  timestamp "Unprivileged mode: disabled Docker support"
fi

if [ -n "$cache_access_url" ]; then
  timestamp "Starting Sprinters Agent ..."
  CACHE_ACCESS_URL=$cache_access_url /start-agent.sh || timestamp "Failed to start the agent, using GitHub's cache"
fi

timestamp "Writing setup info ..."
/setup-info.sh || timestamp "Failed to write setup info, continuing without it"

# Started outside the runner's process tree, so the runner's cleanup of orphan processes after the job leaves it alone
timestamp "Starting usage sampling ..."
nohup /usage.sh sample >/dev/null 2>&1 &

timestamp "Launching Runner with JIT config ..."
# With exec, so that run.sh gets the signals itself. It stops the runner with SIGINT, which processes started in the
# background, like this one, otherwise ignore, and all of their child processes with them. So do they SIGQUIT.
run_quiet exec env --default-signal=INT,QUIT ./run.sh --jitconfig "$jit_config" &
runner_pid=$!
# Every signal handled in the meantime interrupts wait
while [ -d "/proc/$runner_pid" ]; do
  wait "$runner_pid" || true
done
