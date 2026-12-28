#!/bin/bash
# Tracks the peak disk, memory and swap usage, the CPU utilization and the processes killed for lack of memory of the
# job running in this container.
#
# Each container runs a single job, so sampling for the container's lifetime covers the job. The usage left at the
# end of a job misses the peak (temporary files, Docker build layers, ...), which is what the instance must be sized
# for, so this samples throughout and keeps the running maximum.
#
# Usage:
#   usage.sh sample   Sample forever (started in the background by entrypoint.sh)
#   usage.sh start    Mark the start of the job, from which CPU utilization and killed processes are measured
#   usage.sh report   Print the peaks as text
#   usage.sh json     Print the peaks as a JSON object
#   usage.sh cpu-json Print the CPU utilization as a JSON object, or nothing if the start wasn't marked
#   usage.sh event    Print everything as the JSON members to send with an event
#   usage.sh summary  Print the peaks as a compact Markdown fragment
#
# The peaks are kept in a state file with one line per resource:
#   <name> <peak used bytes> <total bytes> <when the peak was first reached, as Unix time>
# Disks are named after their mount point; memory and swap are named "RAM" and "Swap".
#
# The CPU utilization is kept in its own state file, as a single line:
#   <uptime> <busy ticks> <total ticks> <seconds at 0%> <seconds at 5%> ... <seconds at 100%>
# The percentages are of all vCPUs together. Unlike a peak, time must not be added twice, so once the job has started
# only the sampler writes this file.
#
# The processes killed for lack of memory are kept in another one, as the kernel's log is so small that a few more kills
# overwrite the first. One line per process, with the memory it used and whose limit was reached:
#   <seconds since boot> <bytes> <instance|container> <name>
#
# The state files are kept in memory, so that they can still be written when the job has filled up the disk.

readonly state=/dev/shm/sprinters-peak-usage
readonly cpu_state=/dev/shm/sprinters-cpu-usage
readonly oom_state=/dev/shm/sprinters-oom-kills # The number of processes killed before the job
readonly oom_log_state=/dev/shm/sprinters-oom-log
readonly max_oom_killed=5
# The only disk a job writes to: the VM's writable layer of the root overlay and its physical directories, such as
# /var/lib/docker, are folders on the same disk
readonly disk=/
readonly interval=${SPRINTERS_USAGE_SAMPLE_INTERVAL:-5}

# Print the current usage, one line per resource: <name> <used bytes> <total bytes>
current() {
  df -B1 --output=target,used,size "$disk" 2>/dev/null | tail -1
  awk '/^MemTotal:/ {mt=$2} /^MemAvailable:/ {ma=$2} /^SwapTotal:/ {st=$2} /^SwapFree:/ {sf=$2}
       END {
         printf "RAM %.0f %.0f\n", (mt - ma) * 1024, mt * 1024
         if (st > 0) printf "Swap %.0f %.0f\n", (st - sf) * 1024, st * 1024
       }' /proc/meminfo
}

# Replace a state file as a whole, or keep the previous one if there is no space left: save <file> <content>
save() {
  local tmp
  tmp=$(mktemp "$1.XXXXXX" 2>/dev/null) || return 0
  if printf '%s\n' "$2" 2>/dev/null > "$tmp"; then
    mv "$tmp" "$1"
  else
    rm -f "$tmp"
  fi
}

# The peaks as of the last sample. Also kept in this process, in case they can't be written to the state file.
merged=""

# Merge the current usage into the peaks in the state file
sample_once() {
  local now
  now=$(date +%s)
  merged=$({ [ -f "$state" ] && cat "$state"; [ -n "$merged" ] && printf '%s\n' "$merged"; current | sed "s/\$/ $now/"; } \
    | awk '{ if (!($1 in used)) order[n++] = $1
             if (!($1 in used) || $2 + 0 > used[$1]) { used[$1] = $2 + 0; at[$1] = $4 }
             total[$1] = $3 }
           END { for (i = 0; i < n; i++) print order[i], used[order[i]], total[order[i]], at[order[i]] }')
  save "$state" "$merged"
}

# Take one last sample, so usage since the previous one is counted too, and print the peaks
peaks() {
  sample_once
  printf '%s\n' "$merged"
}

# Print the CPU time since boot: <uptime> <busy ticks> <total ticks>
# Waiting for the disk (iowait) isn't busy, as fewer vCPUs wouldn't slow it down. Time taken by the hypervisor (steal)
# is, as the job had work to do. Guest time is already part of the user time.
cpu_counters() {
  awk 'NR == 1 { uptime = $1; next }
       $1 == "cpu" { busy = $2 + $3 + $4 + $7 + $8 + $9
                     printf "%.2f %.0f %.0f\n", uptime, busy, busy + $5 + $6
                     exit }' /proc/uptime /proc/stat
}

# Print the given CPU state with the time since then added at its utilization, rounded to 5%
cpu_add() {
  { printf '%s\n' "$1"; cpu_counters; } | awk '
    NR == 1 { line = $0; uptime = $1; busy = $2; total = $3; for (i = 0; i <= 20; i++) seconds[i] = $(i + 4); next }
    $3 > total {
      step = int(20 * ($2 - busy) / ($3 - total) + 0.5)
      if (step < 0) step = 0
      if (step > 20) step = 20
      seconds[step] += $1 - uptime
      line = $0
      for (i = 0; i <= 20; i++) line = line sprintf(" %.2f", seconds[i])
    }
    END { print line }'
}

# The CPU state as of the last sample, kept in this process for the same reason as the peaks
cpu=""

# Add the time since the last sample to the CPU state, once the job has started
sample_cpu() {
  [ -n "$cpu" ] || cpu=$(cat "$cpu_state" 2>/dev/null)
  [ -n "$cpu" ] || return 0
  cpu=$(cpu_add "$cpu")
  save "$cpu_state" "$cpu"
}

# Print how many processes the kernel killed for lack of memory since boot, including those in containers exceeding their
# own memory limit
oom_kills() {
  awk '$1 == "oom_kill" { print $2 }' /proc/vmstat
}

# Only root can read it
kernel_log() {
  if [ "$(id -u)" = 0 ]; then dmesg; else sudo -n dmesg; fi
}

# Print the processes killed for lack of memory, oldest first, as in their state file
oom_log() {
  { cat "$oom_log_state" 2>/dev/null
    # Names are chosen by the job, so keep only characters that need no escaping in JSON
    kernel_log 2>/dev/null | awk '
      match($0, /Killed process [0-9]+ \(.*\) total-vm:[0-9]+kB, anon-rss:[0-9]+kB/) {
        process = substr($0, RSTART, RLENGTH)
        uptime = $0; sub(/^\[ */, "", uptime); sub(/\].*/, "", uptime)
        rss = process; sub(/.*anon-rss:/, "", rss)
        name = process; sub(/^Killed process [0-9]+ \(/, "", name); sub(/\) total-vm:[^)]*$/, "", name)
        gsub(/[^A-Za-z0-9 ._:\/+@#()-]/, "_", name)
        limit = index($0, "Memory cgroup out of memory") ? "container" : "instance"
        printf "%s %.0f %s %s\n", uptime, rss * 1024, limit, name
      }'
  } | sort -u | sort -s -n -k 1,1
}

oom_kills_seen=0

# Remember the processes killed since the last sample
sample_oom() {
  local kills
  kills=$(oom_kills)
  [ "$kills" != "$oom_kills_seen" ] || return 0
  oom_kills_seen=$kills
  save "$oom_log_state" "$(oom_log)"
}

# Print the first of the given number of processes killed last as a JSON array. The state file can be written by every
# user, so its lines are only printed if they are valid.
oom_killed_json() {
  oom_log | grep -E '^[0-9]+\.[0-9]+ [0-9]+ (instance|container) [A-Za-z0-9 ._:/+@#()-]+$' | tail -n "$1" \
    | head -n "$max_oom_killed" | awk -v now="$(date +%s)" '
      NR == FNR { booted = now - $1; next }
      { name = $0; sub(/^[^ ]+ [^ ]+ [^ ]+ /, "", name)
        out = out (out ? "," : "") sprintf("{\"name\":\"%s\",\"memory_bytes\":%.0f,\"container_limit\":%s,\"at\":%.0f}",
                                           name, $2, $3 == "container" ? "true" : "false", booted + $1) }
      END { print "[" out "]" }' /proc/uptime -
}

case "${1:-}" in
  sample)
    while true; do
      sample_once
      sample_cpu
      sample_oom
      sleep "$interval"
    done
    ;;
  start)
    save "$cpu_state" "$(cpu_counters)$(printf ' 0%.0s' {0..20})"
    save "$oom_state" "$(oom_kills)"
    ;;
  report)
    echo "Peak usage"
    echo "----------"
    peaks | awk '{ printf "%-16s: %6.1f of %6.1f GiB (%3d%%) at %02d:%02d:%02d UTC\n",
                          $1, $2 / 1024^3, $3 / 1024^3, ($3 > 0 ? 100 * $2 / $3 : 0),
                          $4 % 86400 / 3600, $4 % 3600 / 60, $4 % 60 }'
    ;;
  json)
    peaks | awk '
      $1 == "RAM"  { mem = sprintf("\"memory\":{\"used_bytes\":%.0f,\"total_bytes\":%.0f,\"peak_at\":%.0f}", $2, $3, $4); next }
      $1 == "Swap" { swap = sprintf("\"swap\":{\"used_bytes\":%.0f,\"total_bytes\":%.0f,\"peak_at\":%.0f}", $2, $3, $4); next }
      { disks = disks (disks ? "," : "") sprintf("{\"mount\":\"%s\",\"used_bytes\":%.0f,\"total_bytes\":%.0f,\"peak_at\":%.0f}", $1, $2, $3, $4) }
      END {
        out = "\"disks\":[" disks "]"
        if (mem) out = out "," mem
        if (swap) out = out "," swap
        print "{" out "}"
      }'
    ;;
  cpu-json)
    cpu=$(cat "$cpu_state" 2>/dev/null)
    [ -n "$cpu" ] || exit 0
    cpu_add "$cpu" | awk '{ for (i = 4; i <= NF; i++) out = out (i > 4 ? "," : "") sprintf("%.0f", $i)
                            print "{\"seconds_by_utilization_percent\":[" out "]}" }'
    ;;
  event)
    members="\"peak_usage\":$("$0" json)"
    cpu_usage=$("$0" cpu-json)
    [ -z "$cpu_usage" ] || members="$members,\"cpu_usage\":$cpu_usage"
    oom_kills_before=$(cat "$oom_state" 2>/dev/null)
    # Only a number, as the shell would run commands in anything else, and every user can write to /dev/shm
    if [[ "$oom_kills_before" =~ ^[0-9]+$ ]]; then
      kills=$(($(oom_kills) - oom_kills_before))
      members="$members,\"oom_kills\":$kills"
      [ "$kills" -le 0 ] || members="$members,\"oom_killed\":$(oom_killed_json "$kills")"
    fi
    echo "$members"
    ;;
  summary)
    peaks | awk '{ parts = parts (parts ? " · " : "") sprintf("%s %.1f/%.1f GiB", $1, $2 / 1024^3, $3 / 1024^3) }
                 END { print "Peak usage: " parts }'
    ;;
  *)
    echo "Usage: $0 sample|start|report|json|cpu-json|event|summary" >&2
    exit 1
    ;;
esac
