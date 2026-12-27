#!/bin/bash
# job-completed.sh: the peak usage report, the opt-in summary footer and the job-completed event

stub_curl
export SPRINTERS_RUNNER_WEBHOOK=http://webhook
: > /tmp/step_summary

output=$(GITHUB_STEP_SUMMARY=/tmp/step_summary /job-completed.sh)
assert_contains "the peak usage is reported" "Peak usage" "$output"
assert_eq "the summary footer is off by default" "" "$(cat /tmp/step_summary)"
payload=$(cat "$CURL_PAYLOAD")
assert_json "the event payload is valid JSON" "$payload"
assert_eq "the event is job-completed" "job-completed" "$(jq -r .event <<< "$payload")"
assert_ge "the event has the peak usage" 1 "$(jq '.peak_usage.memory.total_bytes' <<< "$payload")"
assert_eq "the event has no CPU usage without a job start" "false" "$(jq 'has("cpu_usage")' <<< "$payload")"

/usage.sh start
/job-completed.sh >/dev/null
payload=$(cat "$CURL_PAYLOAD")
assert_json "the event payload with the CPU usage is valid JSON" "$payload"
assert_eq "the event has the CPU usage" "21" "$(jq '.cpu_usage.seconds_by_utilization_percent | length' <<< "$payload")"
assert_eq "the event still has the peak usage" "true" "$(jq 'has("peak_usage")' <<< "$payload")"
assert_eq "the event has the killed processes" "0" "$(jq '.oom_kills' <<< "$payload")"
rm -f /dev/shm/sprinters-cpu-usage /dev/shm/sprinters-oom-kills

GITHUB_STEP_SUMMARY=/tmp/step_summary SPRINTERS_JOB_SUMMARY=true /job-completed.sh >/dev/null
summary=$(cat /tmp/step_summary)
assert_contains "the summary footer can be enabled" "Powered by [Sprinters](https://sprinters.sh)" "$summary"
assert_contains "the summary footer has the peak usage" "Peak usage: / " "$summary"
assert_eq "the summary footer is a single line" "1" "$(wc -l < /tmp/step_summary)"

output=$(SPRINTERS_JOB_SUMMARY=true /job-completed.sh 2>&1)
assert_not_contains "an enabled footer is skipped without a step summary file" "No such file" "$output"

unset SPRINTERS_RUNNER_WEBHOOK
