#!/bin/bash

/usage.sh report

# Opt-in "Powered by Sprinters" footer with the peak usage on the workflow run summary page
if [ "${SPRINTERS_JOB_SUMMARY:-}" = "true" ] && [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
  echo "<sub>⚡ Powered by [Sprinters](https://sprinters.sh) · $(/usage.sh summary)</sub>" >> "$GITHUB_STEP_SUMMARY"
fi

# The result of the job must not depend on it
/publish-event.sh job-completed "$(/usage.sh event)" || true
