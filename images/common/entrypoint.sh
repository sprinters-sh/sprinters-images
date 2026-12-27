#!/bin/bash
# shellcheck disable=SC2155

if [[ -z "$JITCONFIG" ]]; then
  echo "Error: Missing JITCONFIG"
  exit 1
fi
readonly jit_config=$JITCONFIG
unset JITCONFIG

/publish-event.sh runner-boot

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
trap cleanup_and_exit SIGTERM SIGINT EXIT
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

if [ "$SPRINTERS_AGENT" = "true" ]; then
  timestamp "Starting Sprinters Agent ..."
  # Start within same shell to ensure exported vars are visible
  . /start-agent.sh
fi

timestamp "Writing setup info ..."
/setup-info.sh || timestamp "Failed to write setup info, continuing without it"

# Started outside the runner's process tree, so the runner's cleanup of orphan processes after the job leaves it alone
timestamp "Starting usage sampling ..."
nohup /usage.sh sample >/dev/null 2>&1 &

timestamp "Launching Runner with JIT config ..."
run_quiet ./run.sh --jitconfig "$jit_config" &
wait $!
