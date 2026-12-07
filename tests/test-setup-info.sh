#!/bin/bash
# setup-info.sh: the .setup_info file the runner prints at the top of the "Set up job" step

RUNNER_IMAGE_VERSION='1.2 "quoted" \back	tab' /setup-info.sh /tmp/setup_info
setup_info=$(cat /tmp/setup_info)
assert_json "the setup info is valid JSON" "$setup_info"
assert_eq "the setup info has a single group" "1" "$(jq length <<< "$setup_info")"
assert_eq "the group is named after Sprinters" "Powered by Sprinters" "$(jq -r '.[0].group' <<< "$setup_info")"
detail=$(jq -r '.[0].detail' <<< "$setup_info")
assert_eq "the detail starts with the link" "https://sprinters.sh" "$(head -1 <<< "$detail")"
assert_contains "the detail has the escaped image version" "Image    : 1.2 \"quoted\" \\back	tab" "$detail"
assert_contains "the detail has the vCPUs" "vCPUs    : $(nproc)" "$detail"
