#!/bin/bash
# Exits with an error if Sprinters didn't accept the event. Without a webhook, there is nothing to do.
# shellcheck disable=SC2155

readonly event_name=$1
# Optional extra JSON members for the payload, e.g. "\"key\":{...}"
readonly extra=${2:-}
readonly url="$SPRINTERS_RUNNER_WEBHOOK"
if [ -z "$url" ]; then
  echo "Skipping event publishing for event: $event_name"
  exit 0
fi

get_env_value_string() {
  local var_name="$1"
  if [[ -n "${!var_name+x}" ]]; then
    echo "\"${!var_name}\""
  else
    echo "null"
  fi
}

get_env_value_number() {
  local var_name="$1"
  if [[ -n "${!var_name+x}" ]]; then
    echo "${!var_name}"
  else
    echo "null"
  fi
}


readonly event="\"event\":\"$event_name\""
readonly hostname="\"hostname\":\"$(hostname)\""
readonly timestamp="\"timestamp\":\"$(date -u -Ins  | tr ',' '.' | cut -c1-23)Z\""
readonly runner_name="\"runner_name\":$(get_env_value_string RUNNER_NAME)"
readonly repository_id="\"repository_id\":$(get_env_value_number GITHUB_REPOSITORY_ID)"
readonly workflow_run_id="\"workflow_run_id\":$(get_env_value_number GITHUB_RUN_ID)"
readonly workflow_run_attempt="\"workflow_run_attempt\":$(get_env_value_number GITHUB_RUN_ATTEMPT)"

uuid=$(cat /proc/sys/kernel/random/uuid)
payload="{$event,$hostname,$timestamp,$runner_name,$repository_id,$workflow_run_id,$workflow_run_attempt${extra:+,$extra}}"
sha256=$(printf "%s" "$payload" | sha256sum | awk '{print $1}')

# With retries, as Sprinters can be unreachable for a moment while it is deployed. It ignores events it gets twice.
# With a limit on all attempts together: the runner only starts, and the job only runs, once their events are sent, and
# an instance that is terminated only has about 10 seconds left.
status=$(timeout 10 curl -s -k "$url" --max-time 3 --retry 9 --retry-delay 1 --retry-all-errors \
  -H "Content-Type: application/json" \
  -H "X-Runner-Delivery: $uuid" \
  -H "X-Runner-Action: event" \
  -H "X-Runner-Sha256: $sha256" \
  -o /dev/null -w '%{http_code}' -d "$payload")
if [ "$status" != "200" ]; then
  echo "$event event publishing failed (HTTP status: ${status:-none})"
  exit 1
fi
