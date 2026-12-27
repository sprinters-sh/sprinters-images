#!/bin/bash

/usage.sh report

# Opt-in "Powered by Sprinters" footer with the peak usage on the workflow run summary page
if [ "${SPRINTERS_JOB_SUMMARY:-}" = "true" ] && [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
  echo "<sub>⚡ Powered by [Sprinters](https://sprinters.sh) · $(/usage.sh summary)</sub>" >> "$GITHUB_STEP_SUMMARY"
fi

cpu_usage=$(/usage.sh cpu-json)
/publish-event.sh job-completed "\"peak_usage\":$(/usage.sh json)${cpu_usage:+,\"cpu_usage\":$cpu_usage}"
