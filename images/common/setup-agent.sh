#!/bin/bash
# Installs the agent that keeps the caches of jobs in S3 (https://github.com/sprinters-sh/sprinters-agent).
# After setup-runner.sh, as it checks that the runner can be pointed to the agent.

# Fail-fast
set -euo pipefail

readonly agent_version=$1
# The checksums of this version, to be changed with it
if [ "$(uname -m)" = "aarch64" ]; then
  readonly agent_arch=arm64
  readonly sha256=98ad1cdbfe947a3c200061b07c0105e3e5204d7210ef7f012c4189de9df41eb0
else
  readonly agent_arch=x64
  readonly sha256=c609fce7985347ffcc25ea2d1414d8a33dbcea625ae38e7a8967b3ff3d8c75b5
fi

archive=$(mktemp)
wget -q "https://github.com/sprinters-sh/sprinters-agent/releases/download/$agent_version/sprinters-agent-$agent_arch.tar.gz" \
  -O "$archive"
echo "$sha256  $archive" | sha256sum -c
sudo mkdir /sprinters-agent
sudo tar -xzf "$archive" -C /sprinters-agent --no-same-owner
rm "$archive"

# start-agent.sh renames this variable, for which a new version of the runner must still have it exactly once
count=$(LC_ALL=C grep -aoP 'A\x00C\x00T\x00I\x00O\x00N\x00S\x00_\x00R\x00E\x00S\x00U\x00L\x00T\x00S\x00_\x00U\x00R\x00L\x00' \
  /home/runner/bin/Runner.Worker.dll | tr -d '\0' | grep -o ACTIONS_RESULTS_URL | wc -l)
if [ "$count" != 1 ]; then
  echo "Error: Runner.Worker.dll has ACTIONS_RESULTS_URL $count times instead of once"
  exit 1
fi
