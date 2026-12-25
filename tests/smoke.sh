#!/bin/bash
# Smoke tests a built image: the runner starts, and Docker works the way it does in a job, for a user without
# supplementary groups like in the VMs.
#
# Usage: tests/smoke.sh <image>
set -euo pipefail

readonly image=$1

docker run --rm "$image" ./config.sh --version

# Several times, but only pulling an image once, as the first problem starting Docker on Ubuntu 26.04 only hit a quarter of the starts
for i in 1 2 3 4 5; do
  echo "=== Docker start $i ==="
  # Only /var/lib/docker is a volume, like in the VMs: overlay filesystems can't be nested, so Docker must keep everything there
  docker run --rm --privileged -e START="$i" --user root -v /var/lib/docker --entrypoint bash "$image" -c '
    [ -b /dev/loop0 ] || mknod /dev/loop0 b 7 0
    exec setpriv --reuid runner --regid runner --clear-groups bash -c "
      /start-docker.sh > /tmp/start-docker.log 2>&1 || { tail -n 20 /tmp/start-docker.log; exit 1; }
      /job-started.sh > /dev/null || exit 1
      [ \$START != 1 ] || docker run --rm hello-world | grep Hello"'
done
