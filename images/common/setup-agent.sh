#!/bin/bash
# Installs the agent that keeps the caches of jobs in S3 (https://github.com/sprinters-sh/sprinters-agent), and zstd.
# After setup-runner.sh, as it checks that the runner can be pointed to the agent.

# Fail-fast
set -euo pipefail

readonly agent_version=$1
# The checksums of this version, to be changed with it
if [ "$(uname -m)" = "aarch64" ]; then
  readonly agent_arch=arm64
  readonly sha256=b7870906daee5e28de1c26e7ed55a1ca529490cf29cecc93ffadb9ec6abb2a69
else
  readonly agent_arch=x64
  readonly sha256=55107ed559378c31567a0ddaa2407b6e65a071c8536c65697fd7bb47ae7ae0a3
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

# Only missing in the minimal images. Without it, GitHub's cache client falls back to gzip, which takes 4 times as long to
# unpack a cache and 8 times as long to pack it, and can't use the caches of jobs on the other images.
if ! command -v zstd > /dev/null; then
  sudo apt-get update -qq
  sudo apt-get install -qqy --no-install-recommends zstd
  sudo rm -rf /var/lib/apt/lists/*
fi
# Apt-get doesn't always fail in these images
zstd --version
