#!/usr/bin/env bash
# Prints the tag of the base image of a variant, which changes with everything the base image is built from. The versions
# of GitHub's runner, of the agent and of the other architecture's image aren't part of it.
#
# Usage: images/base-tag.sh <Dockerfile> <runner image version> <minimal> <slim>
set -euo pipefail

readonly dockerfile=$1 version=$2 minimal=$3 slim=$4
images=$(cd "$(dirname "$0")" && pwd)
readonly images

hash=$({
  echo "$version $minimal $slim"
  # shellcheck disable=SC2016
  sed '/^FROM \${BASE_IMAGE} /,$d; /^ARG RUNNER_VERSION=/d; /^ARG AGENT_VERSION=/d; /^ARG RUNNER_IMAGE_VERSION.*=/d' "$dockerfile"
  cd "$images"
  find build common/setup-as-root.sh -type f -print0 | LC_ALL=C sort -z | xargs -0 sha256sum
} | sha256sum | cut -c1-12)

echo "base-$version-$hash"
