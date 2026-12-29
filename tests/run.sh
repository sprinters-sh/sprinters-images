#!/bin/bash
# Runs the tests of the scripts in images/common in a stock container of every Ubuntu version the images are built on,
# so they use the same shell and tools (e.g. mawk) as the images.
#
# Usage: tests/run.sh [ubuntu version ...]   (default: all)
set -uo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
readonly repo
versions=("$@")
if [ ${#versions[@]} -eq 0 ]; then
  for dockerfile in "$repo"/images/Dockerfile-ubuntu-*; do
    versions+=("${dockerfile##*-}")
  done
fi

logs=$(mktemp -d)
readonly logs
trap 'rm -rf "$logs"' EXIT

# In parallel, as the tests mostly wait
pids=()
for version in "${versions[@]}"; do
  # SYS_ADMIN lets them mount a small filesystem that they can fill.
  # A small tmpfs at /var/lib/docker gives the usage tests a separate filesystem whose usage they control
  docker run --rm --cap-add SYS_ADMIN --security-opt apparmor=unconfined --tmpfs /var/lib/docker:size=64m \
    -v "$repo:/repo:ro" "ubuntu:$version" bash /repo/tests/in-container.sh > "$logs/$version" 2>&1 &
  pids+=($!)
done

status=0
for i in "${!versions[@]}"; do
  wait "${pids[$i]}" || status=1
  echo "=== Ubuntu ${versions[$i]} ==="
  cat "$logs/${versions[$i]}"
done
exit $status
