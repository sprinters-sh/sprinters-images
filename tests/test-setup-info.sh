#!/bin/bash
# setup-info.sh: the .setup_info file the runner prints at the top of the "Set up job" step

ImageVersion='1.2 "quoted" \back	tab' /setup-info.sh /tmp/setup_info
setup_info=$(cat /tmp/setup_info)
assert_json "the setup info is valid JSON" "$setup_info"
assert_eq "the setup info has a single group" "1" "$(jq length <<< "$setup_info")"
assert_eq "the group is named after Sprinters" "Powered by Sprinters" "$(jq -r '.[0].group' <<< "$setup_info")"
detail=$(jq -r '.[0].detail' <<< "$setup_info")
assert_eq "the detail starts with the link" "https://sprinters.sh" "$(head -1 <<< "$detail")"
assert_contains "the detail has the escaped image version" "Image    : 1.2 \"quoted\" \\back	tab" "$detail"
assert_contains "the detail has the vCPUs" "vCPUs    : $(nproc)" "$detail"

# The kernel doesn't see the little RAM the firmware reserves. In MiB, spread over two zones.
for size in "498 0.5" "1003 1" "8111 8" "16303 16" "393100 384" "1572750 1536" "8192 8"; do
  pages=$((${size% *} * 1024 * 1024 / $(getconf PAGESIZE)))
  printf 'Node 0, zone DMA\n  pages free 1\n        present  1000\n        managed  900\nNode 0, zone Normal\n        present  %s\n' \
    $((pages - 1000)) > /tmp/zoneinfo
  SPRINTERS_ZONEINFO_FILE=/tmp/zoneinfo /setup-info.sh /tmp/setup_info
  assert_contains "${size% *} MiB of usable RAM are shown as ${size#* } GiB" "RAM      : ${size#* } GiB" \
    "$(jq -r '.[0].detail' /tmp/setup_info)"
done
