#!/bin/bash

/usage.sh start
/publish-event.sh job-started

# The runner passes it to all later steps, also in containers
if [ -f /dev/shm/sprinters-agent-url ]; then
  echo "ACTIONS_RESULTS_URL=$(cat /dev/shm/sprinters-agent-url)" >> "$GITHUB_ENV"
fi

# shellcheck disable=SC2155
readonly privileged=$( [ -b /dev/loop0 ] && echo "true" || echo "false" )
if [ "$privileged" = "true" ]; then
  # Fail the job with the reason, rather than hang until its timeout, when Docker doesn't start
  readonly docker_timeout=60
  until docker info >/dev/null 2>&1; do
    if [ "$SECONDS" -ge "$docker_timeout" ]; then
      echo "Error: Docker daemon not ready after $docker_timeout seconds"
      docker info 2>&1 | tail -n 5
      echo "Last lines of the Docker daemon log:"
      tail -n 20 /home/runner/dockerd.log
      exit 1
    fi
    echo "Waiting for Docker daemon to be ready..."
    sleep 1
  done
fi

echo
echo "Environment Variables"
echo "---------------------"
env | sort
