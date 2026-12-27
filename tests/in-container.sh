#!/bin/bash
# Runs the tests inside a stock Ubuntu container, with the scripts installed at the paths the images use.
set -uo pipefail

readonly repo=/repo

export DEBIAN_FRONTEND=noninteractive
if ! { apt-get update -qq && apt-get install -y -qq jq curl; } >/dev/null 2>&1; then
  echo "Failed to install jq and curl"
  exit 1
fi
for script in "$repo"/images/common/*.sh; do
  install -m 555 "$script" "/$(basename "$script")"
done

# shellcheck source=tests/lib.sh
source "$repo/tests/lib.sh"
for test in "$repo"/tests/test-*.sh; do
  basename "$test"
  # shellcheck disable=SC1090
  source "$test"
done

if [ "$failures" -gt 0 ]; then
  echo "$failures assertion(s) failed"
  exit 1
fi
echo "All tests passed"
