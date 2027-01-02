#!/bin/bash
# Smoke tests a built image: the runner starts, and Docker works the way it does in a job, for a user without
# supplementary groups like in the VMs.
#
# Usage: tests/smoke.sh <image>
set -euo pipefail

readonly image=$1

docker run --rm "$image" ./config.sh --version

echo "=== zstd ==="
docker run --rm "$image" zstd --version

echo "=== Agent ==="
docker run --rm --cap-add NET_ADMIN -e CACHE_ACCESS_URL=http://127.0.0.1:1/ -e GITHUB_ENV=/tmp/github_env "$image" bash -ec '
  /start-agent.sh
  ./config.sh --version > /dev/null
  [ "$(tr -d "\0" < bin/Runner.Worker.dll | grep -ao "ACTIONS_RESULTS_.RL")" = ACTIONS_RESULTS_ORL ]
  /job-started.sh > /dev/null
  grep -x "ACTIONS_RESULTS_URL=http://169.254.31.85:31385/" /tmp/github_env
  # Without the token of a job, it refuses the request itself
  curl -s -o /dev/null -w "The agent answers with status %{http_code}\n" -X POST -d "{}" -H "Content-Type: application/json" \
    http://169.254.31.85:31385/twirp/github.actions.results.api.v1.CacheService/GetCacheEntryDownloadURL'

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
