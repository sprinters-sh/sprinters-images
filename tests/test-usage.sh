#!/bin/bash
# usage.sh: peak tracking, and the report, JSON and summary formats

readonly usage_state=/tmp/sprinters-peak-usage

# Regression: under mawk, a resource whose first sample was 0 never got a peak, which shifted its total into the
# peak column when the state file was read back
rm -f "$usage_state"
/usage.sh report >/dev/null
assert_eq "an empty filesystem is sampled as 0 used" "/var/lib/docker 0 67108864" \
  "$(grep '^/var/lib/docker ' "$usage_state")"
/usage.sh report >/dev/null
assert_eq "an empty filesystem stays at 0 used on later samples" "/var/lib/docker 0 67108864" \
  "$(grep '^/var/lib/docker ' "$usage_state")"

# The peak is kept after the usage goes back down
rm -f "$usage_state"
SPRINTERS_USAGE_SAMPLE_INTERVAL=1 /usage.sh sample &
sampler=$!
sleep 2
head -c 32M /dev/zero > /var/lib/docker/peak
sleep 3
rm /var/lib/docker/peak
sleep 2
kill "$sampler"
wait "$sampler" 2>/dev/null
assert_eq "the file is gone again" "0" "$(df -B1 --output=used /var/lib/docker | tail -1 | tr -d ' ')"
assert_ge "the peak includes the deleted file" 33554432 "$(awk '$1 == "/var/lib/docker" { print $2 }' "$usage_state")"

report=$(/usage.sh report)
assert_contains "the report has a header" "Peak usage" "$report"
assert_contains "the report lists the root filesystem" "/               :" "$report"
assert_contains "the report lists separate filesystems" "/var/lib/docker :    0.0 of    0.1 GiB" "$report"
assert_contains "the report lists memory" "RAM             :" "$report"

json=$(/usage.sh json)
assert_json "the JSON is valid" "$json"
assert_eq "the JSON lists the disks" '["/","/var/lib/docker"]' "$(jq -c '[.disks[].mount]' <<< "$json")"
assert_ge "the JSON has the peak in bytes" 33554432 \
  "$(jq '.disks[] | select(.mount == "/var/lib/docker") | .used_bytes' <<< "$json")"
assert_ge "the JSON has the total memory" 1 "$(jq '.memory.total_bytes' <<< "$json")"

summary=$(/usage.sh summary)
assert_contains "the summary lists the peaks" "Peak usage: / " "$summary"
assert_contains "the summary lists separate filesystems" " · /var/lib/docker 0.0/0.1 GiB · RAM " "$summary"

# A full disk, on which the state file can't be written, loses neither the earlier peaks nor the current usage
mkdir -p /tmp/full
mount -t tmpfs -o size=1m tmpfs /tmp/full
sed 's#^readonly state=.*#readonly state=/tmp/full/peak-usage#' /usage.sh > /tmp/usage-full.sh
chmod +x /tmp/usage-full.sh
/tmp/usage-full.sh json >/dev/null
saved=$(cat /tmp/full/peak-usage)
head -c 2M /dev/zero > /tmp/full/fill 2>/dev/null
json=$(/tmp/usage-full.sh json)
assert_eq "the peaks are reported while the disk is full" '["/","/var/lib/docker"]' "$(jq -c '[.disks[].mount]' <<< "$json")"
assert_eq "the state file is kept while the disk is full" "$saved" "$(cat /tmp/full/peak-usage)"
assert_eq "no temporary file is left behind" "fill peak-usage" "$(cd /tmp/full && echo *)"
umount /tmp/full
