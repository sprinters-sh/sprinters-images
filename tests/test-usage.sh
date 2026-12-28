#!/bin/bash
# usage.sh: peak tracking, and the report, JSON and summary formats

readonly usage_state=/dev/shm/sprinters-peak-usage

rm -f "$usage_state"
report=$(/usage.sh report)
assert_contains "the report lists the root disk" "/               :" "$report"
assert_not_contains "the report doesn't list Docker's directory, which is on the same disk" "/var/lib/docker" "$report"

# From here on with a small disk whose usage the test controls
sed 's#^readonly disk=/$#readonly disk=/var/lib/docker#; s#"$0"#/tmp/usage-disk.sh#' /usage.sh > /tmp/usage-disk.sh
chmod +x /tmp/usage-disk.sh

# Regression: under mawk, a resource whose first sample was 0 never got a peak, which shifted its total into the
# peak column when the state file was read back
rm -f "$usage_state"
/tmp/usage-disk.sh report >/dev/null
assert_eq "an empty filesystem is sampled as 0 used" "/var/lib/docker 0 67108864" \
  "$(grep '^/var/lib/docker ' "$usage_state")"
/tmp/usage-disk.sh report >/dev/null
assert_eq "an empty filesystem stays at 0 used on later samples" "/var/lib/docker 0 67108864" \
  "$(grep '^/var/lib/docker ' "$usage_state")"

# The peak is kept after the usage goes back down
rm -f "$usage_state"
SPRINTERS_USAGE_SAMPLE_INTERVAL=1 /tmp/usage-disk.sh sample &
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

report=$(/tmp/usage-disk.sh report)
assert_contains "the report has a header" "Peak usage" "$report"
assert_contains "the report lists the disk" "/var/lib/docker :    0.0 of    0.1 GiB" "$report"
assert_contains "the report lists memory" "RAM             :" "$report"

json=$(/tmp/usage-disk.sh json)
assert_json "the JSON is valid" "$json"
assert_eq "the JSON lists the disk" '["/var/lib/docker"]' "$(jq -c '[.disks[].mount]' <<< "$json")"
assert_ge "the JSON has the peak in bytes" 33554432 \
  "$(jq '.disks[] | select(.mount == "/var/lib/docker") | .used_bytes' <<< "$json")"
assert_ge "the JSON has the total memory" 1 "$(jq '.memory.total_bytes' <<< "$json")"

summary=$(/tmp/usage-disk.sh summary)
assert_contains "the summary lists the peaks" "Peak usage: /var/lib/docker " "$summary"
assert_contains "the summary lists the disk, memory and swap" "/var/lib/docker 0.0/0.1 GiB · RAM " "$summary"

# A full disk, on which the state file can't be written, loses neither the earlier peaks nor the current usage
mkdir -p /tmp/full
mount -t tmpfs -o size=1m tmpfs /tmp/full
sed 's#^readonly state=.*#readonly state=/tmp/full/peak-usage#' /tmp/usage-disk.sh > /tmp/usage-full.sh
chmod +x /tmp/usage-full.sh
/tmp/usage-full.sh json >/dev/null
saved=$(cat /tmp/full/peak-usage)
head -c 2M /dev/zero > /tmp/full/fill 2>/dev/null
json=$(/tmp/usage-full.sh json)
assert_eq "the peaks are reported while the disk is full" '["/var/lib/docker"]' "$(jq -c '[.disks[].mount]' <<< "$json")"
assert_eq "the state file is kept while the disk is full" "$saved" "$(cat /tmp/full/peak-usage)"
assert_eq "no temporary file is left behind" "fill peak-usage" "$(cd /tmp/full && echo *)"
umount /tmp/full

# CPU utilization, with CPU counters the test controls
readonly cpu_state=/dev/shm/sprinters-cpu-usage
sed 's#/proc/uptime /proc/stat#/tmp/uptime /tmp/stat#' /usage.sh > /tmp/usage-cpu.sh
chmod +x /tmp/usage-cpu.sh

# counters <uptime> <user> <system> <idle> <iowait> <steal>
counters() {
  echo "$1 0" > /tmp/uptime
  printf 'cpu  %s 0 %s %s %s 0 0 %s 0 0\ncpu0 1 1 1 1 1 1 1 1 1 1\n' "$2" "$3" "$4" "$5" "$6" > /tmp/stat
}
# seconds: the non-zero entries, as <percent>:<seconds>
seconds() {
  /tmp/usage-cpu.sh cpu-json | jq -r '.seconds_by_utilization_percent | to_entries | map(select(.value > 0) | "\(.key * 5):\(.value)") | join(" ")'
}

rm -f "$cpu_state"
assert_eq "no CPU usage is printed before the job starts" "" "$(/usage.sh cpu-json)"

# The counters start above 2^31, which mawk must not print in scientific notation
counters 1000.50 3000000000 0 5000000000 0 0
/tmp/usage-cpu.sh start
json=$(/tmp/usage-cpu.sh cpu-json)
assert_json "the CPU JSON is valid" "$json"
assert_eq "the CPU JSON has an entry for every 5%" "21" "$(jq '.seconds_by_utilization_percent | length' <<< "$json")"
assert_eq "no time has passed at the start" "" "$(seconds)"

counters 1010.50 3000001000 1000 5000001000 1000 0
assert_eq "user and system time are busy, idle and iowait aren't" "50:10" "$(seconds)"
assert_eq "printing the CPU usage doesn't count time twice" "50:10" "$(seconds)"

counters 1010.50 3000000000 0 5000000000 0 4000
assert_eq "steal is busy" "100:10" "$(seconds)"

# The sampler adds up the time of each sample
counters 1000.50 3000000000 0 5000000000 0 0
/tmp/usage-cpu.sh start
SPRINTERS_USAGE_SAMPLE_INTERVAL=1 /tmp/usage-cpu.sh sample &
sampler=$!
sleep 2
counters 1010.50 3000004000 0 5000000000 0 0
sleep 3
counters 1030.50 3000004400 0 5000007600 0 0
sleep 3
kill "$sampler"
wait "$sampler" 2>/dev/null
counters 1035.50 3000004400 0 5000009600 0 0
assert_eq "the time is added up by utilization, up to now" "0:5 5:20 100:10" "$(seconds)"
rm -f "$cpu_state"

# Processes killed for lack of memory, with a counter the test controls
sed 's#/proc/vmstat#/tmp/vmstat#; s#"$0"#/usage.sh#' /usage.sh > /tmp/usage-oom.sh
chmod +x /tmp/usage-oom.sh
rm -f /dev/shm/sprinters-oom-kills
assert_eq "no killed processes are reported before the job starts" "false" "$(jq 'has("oom_kills")' <<< "{$(/tmp/usage-oom.sh event)}")"
echo "oom_kill 3" > /tmp/vmstat
/tmp/usage-oom.sh start
assert_eq "processes killed before the job don't count" "0" "$(jq .oom_kills <<< "{$(/tmp/usage-oom.sh event)}")"
echo "oom_kill 5" > /tmp/vmstat
assert_eq "processes killed during the job count" "2" "$(jq .oom_kills <<< "{$(/tmp/usage-oom.sh event)}")"
echo 'x[$(touch /tmp/injected)]' > /dev/shm/sprinters-oom-kills
assert_eq "an invalid number is ignored" "false" "$(jq 'has("oom_kills")' <<< "{$(/tmp/usage-oom.sh event)}")"
assert_eq "commands in the number aren't run" "false" "$([ -e /tmp/injected ] && echo true || echo false)"
rm -f "$cpu_state" /dev/shm/sprinters-oom-kills
