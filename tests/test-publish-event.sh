#!/bin/bash
# publish-event.sh: the event payload sent to the Sprinters webhook

stub_curl

output=$(/publish-event.sh job-started)
assert_contains "events are skipped without a webhook" "Skipping event publishing" "$output"
assert_eq "nothing is sent without a webhook" "false" "$([ -f "$CURL_PAYLOAD" ] && echo true || echo false)"

SPRINTERS_RUNNER_WEBHOOK=http://webhook GITHUB_RUN_ID=42 RUNNER_NAME=runner-1 /publish-event.sh job-started
payload=$(cat "$CURL_PAYLOAD")
assert_json "the payload is valid JSON" "$payload"
assert_eq "the payload has the event" "job-started" "$(jq -r .event <<< "$payload")"
assert_eq "the payload has numbers" "42" "$(jq .workflow_run_id <<< "$payload")"
assert_eq "the payload has strings" "runner-1" "$(jq -r .runner_name <<< "$payload")"
assert_eq "the payload has nulls for unset values" "null" "$(jq .repository_id <<< "$payload")"
assert_eq "the payload has no extra members by default" "false" "$(jq 'has("peak_usage")' <<< "$payload")"

SPRINTERS_RUNNER_WEBHOOK=http://webhook /publish-event.sh job-completed '"peak_usage":{"disks":[]}'
payload=$(cat "$CURL_PAYLOAD")
assert_json "the payload with extra members is valid JSON" "$payload"
assert_eq "the payload has the extra members" '{"disks":[]}' "$(jq -c .peak_usage <<< "$payload")"
