#!/bin/bash

# Fail-fast
set -euo pipefail

readonly runner_version=$1
# shellcheck disable=SC2155
readonly ARM64=$([ "$(uname -m)" = "aarch64" ] && echo "true")
if [ "$ARM64" = "true" ]; then
    runner_arch="arm64"
else
    runner_arch="x64"
fi
readonly agent_download_url=https://github.com/actions/runner/releases/download/v$runner_version/actions-runner-linux-$runner_arch-$runner_version.tar.gz

readonly dest=/home/runner
readonly archive=/runner.tar.gz

sudo mkdir -p $dest
sudo wget "$agent_download_url" -O $archive
sudo tar -xvzf $archive -C $dest
sudo rm $archive

# Install the runner's .NET runtime dependencies (e.g. libicu), which aren't necessarily pulled in
# by the packages installed elsewhere, especially in minimal images. installdependencies.sh probes
# for the right package names itself, so this stays correct across Ubuntu versions.
sudo $dest/bin/installdependencies.sh
