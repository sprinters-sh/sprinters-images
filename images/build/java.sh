#!/usr/bin/env bash

# Java is a prerequisite of several tools that are installed in parallel, so it gets its own stage

source "$(dirname "${BASH_SOURCE[0]}")/env.sh"

if [ "$MINIMAL" != "true" ]; then
  # Download Maven from Maven Central, which has the same files. Apache's archive is slow and sometimes unreachable, and the
  # script only tries its fallback after 20 attempts.
  sed -i 's|^mavenPrimaryUrl=.*|mavenPrimaryUrl="https://repo.maven.apache.org/maven2/org/apache/maven/apache-maven/${mavenLatest}/apache-maven-${mavenLatest}-bin.zip"|' \
    "${SCRIPTS}"/install-java-tools.sh
  upstream install-java-tools.sh
fi
