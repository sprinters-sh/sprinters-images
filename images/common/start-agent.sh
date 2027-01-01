#!/bin/bash
# Starts the agent that keeps the caches of the job in S3, and points the runner in the current folder to it. If anything
# goes wrong, the runner stays as it is, so that the job uses GitHub's cache.
#
# CACHE_ACCESS_URL is where the agent asks Sprinters for access. It is a secret of this runner.
set -euo pipefail

# Link-local, as containers can't reach localhost. The agent adds it to the VM, for which it needs root.
export AGENT_ADDRESS=${AGENT_ADDRESS:-169.254.31.85:31385}
readonly url_file=/dev/shm/sprinters-agent-url
readonly worker=bin/Runner.Worker.dll

# Started again if it ends, e.g. killed for lack of memory, as the runner can't be pointed back to GitHub
(while true; do
  sudo --preserve-env=CACHE_ACCESS_URL,AGENT_ADDRESS /sprinters-agent/sprinters-agent || true
  echo "The agent ended, starting it again ..."
  sleep 1
done) &
readonly agent=$!

for ((i = 0; ; i++)); do
  if (exec 3<> "/dev/tcp/${AGENT_ADDRESS%:*}/${AGENT_ADDRESS##*:}") 2>/dev/null; then
    break
  fi
  if [ "$i" -ge 50 ]; then
    echo "Error: The agent isn't listening"
    kill "$agent"
    exit 1
  fi
  sleep 0.1
done

# The runner sets this variable for each action, overwriting the one of job-started.sh. It is stored as UTF-16.
LC_ALL=C sed -i 's/\(A\x00C\x00T\x00I\x00O\x00N\x00S\x00_\x00R\x00E\x00S\x00U\x00L\x00T\x00S\x00_\x00\)U\(\x00R\x00L\x00\)/\1O\2/' "$worker"

# For job-started.sh
echo "http://$AGENT_ADDRESS/" > "$url_file"
