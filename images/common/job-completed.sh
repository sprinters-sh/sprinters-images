#!/bin/bash

echo "Temp usage : $(df | grep /dev | head -1  | awk '{print $5}')"

# Opt-in "Powered by Sprinters" footer on the workflow run summary page
if [ "${SPRINTERS_JOB_SUMMARY:-}" = "true" ] && [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
  echo '<sub>⚡ Powered by [Sprinters](https://sprinters.sh)</sub>' >> "$GITHUB_STEP_SUMMARY"
fi

/publish-event.sh job-completed
