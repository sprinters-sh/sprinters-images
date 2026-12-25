#!/bin/bash
# Tracks the peak disk, memory and swap usage of the job running in this container.
#
# Each container runs a single job, so sampling for the container's lifetime covers the job. The usage left at the
# end of a job misses the peak (temporary files, Docker build layers, ...), which is what the instance must be sized
# for, so this samples throughout and keeps the running maximum.
#
# Usage:
#   usage.sh sample   Sample forever (started in the background by entrypoint.sh)
#   usage.sh report   Print the peaks as text
#   usage.sh json     Print the peaks as a JSON object
#   usage.sh summary  Print the peaks as a compact Markdown fragment
#
# The peaks are kept in a state file with one line per resource: <name> <peak used bytes> <total bytes>
# Disks are named after their mount point; memory and swap are named "RAM" and "Swap".

readonly state=/tmp/sprinters-peak-usage
readonly interval=${SPRINTERS_USAGE_SAMPLE_INTERVAL:-5}

# The distinct filesystems a job writes to: the root, every disk mounted into the container (except the files Docker
# bind-mounts below /etc) and Docker's data directory. Paths on the same filesystem are only counted once.
filesystems() {
  {
    echo /
    echo /var/lib/docker
    lsblk -n -l -o MOUNTPOINTS 2>/dev/null | grep '^/' | grep -v '^/etc/'
  } | while read -r path; do
    [ -e "$path" ] && df -B1 --output=source,target "$path" 2>/dev/null | tail -1
  done | awk '!seen[$1]++ { print $2 }'
}

# Print the current usage, one line per resource: <name> <used bytes> <total bytes>
current() {
  local mount
  for mount in "$@"; do
    df -B1 --output=target,used,size "$mount" 2>/dev/null | tail -1
  done
  awk '/^MemTotal:/ {mt=$2} /^MemAvailable:/ {ma=$2} /^SwapTotal:/ {st=$2} /^SwapFree:/ {sf=$2}
       END {
         printf "RAM %.0f %.0f\n", (mt - ma) * 1024, mt * 1024
         if (st > 0) printf "Swap %.0f %.0f\n", (st - sf) * 1024, st * 1024
       }' /proc/meminfo
}

# The peaks as of the last sample. Also kept in memory, as they can't be written to the state file while the disk is full.
merged=""

# Merge the current usage into the peaks in the state file
sample_once() {
  local tmp
  merged=$({ [ -f "$state" ] && cat "$state"; [ -n "$merged" ] && printf '%s\n' "$merged"; current "$@"; } \
    | awk '{ if (!($1 in used)) { order[n++] = $1; used[$1] = $2 + 0 } else if ($2 + 0 > used[$1]) used[$1] = $2 + 0
             total[$1] = $3 }
           END { for (i = 0; i < n; i++) print order[i], used[order[i]], total[order[i]] }')
  tmp=$(mktemp "$state.XXXXXX" 2>/dev/null) || return 0
  if printf '%s\n' "$merged" 2>/dev/null > "$tmp"; then
    mv "$tmp" "$state"
  else
    rm -f "$tmp"
  fi
}

# Take one last sample, so usage since the previous one is counted too, and print the peaks
peaks() {
  local mounts
  mapfile -t mounts < <(filesystems)
  sample_once "${mounts[@]}"
  printf '%s\n' "$merged"
}

case "${1:-}" in
  sample)
    mapfile -t mounts < <(filesystems)
    while true; do
      sample_once "${mounts[@]}"
      sleep "$interval"
    done
    ;;
  report)
    echo "Peak usage"
    echo "----------"
    peaks | awk '{ printf "%-16s: %6.1f of %6.1f GiB (%d%%)\n", $1, $2 / 1024^3, $3 / 1024^3, ($3 > 0 ? 100 * $2 / $3 : 0) }'
    ;;
  json)
    peaks | awk '
      $1 == "RAM"  { mem = sprintf("\"memory\":{\"used_bytes\":%.0f,\"total_bytes\":%.0f}", $2, $3); next }
      $1 == "Swap" { swap = sprintf("\"swap\":{\"used_bytes\":%.0f,\"total_bytes\":%.0f}", $2, $3); next }
      { disks = disks (disks ? "," : "") sprintf("{\"mount\":\"%s\",\"used_bytes\":%.0f,\"total_bytes\":%.0f}", $1, $2, $3) }
      END {
        out = "\"disks\":[" disks "]"
        if (mem) out = out "," mem
        if (swap) out = out "," swap
        print "{" out "}"
      }'
    ;;
  summary)
    peaks | awk '{ parts = parts (parts ? " · " : "") sprintf("%s %.1f/%.1f GiB", $1, $2 / 1024^3, $3 / 1024^3) }
                 END { print "Peak usage: " parts }'
    ;;
  *)
    echo "Usage: $0 sample|report|json|summary" >&2
    exit 1
    ;;
esac
