#!/bin/bash
# Writes the runner's .setup_info file. The runner prints its groups at the top of the "Set up job" step, right after
# its version, which is where we show that the job is powered by Sprinters along with the instance's specs.
#
# Usage: setup-info.sh [file]   (default: /home/runner/.setup_info)

readonly file=${1:-/home/runner/.setup_info}

# Escape a string for use inside a JSON string literal
json_escape() {
  local s=$1
  s=${s//\\/\\\\}
  s=${s//\"/\\\"}
  s=${s//$'\t'/\\t}
  s=${s//$'\n'/\\n}
  echo -n "$s"
}

# The RAM of the instance in GiB, rounded up as the firmware reserves a little of it. Not MemTotal, which also lacks what
# the kernel reserves, several GiB on large instances. Not lshw either: it takes 2 to 3 seconds, for which the runner waits.
ram_gib() {
  awk -v page_size="$(getconf PAGESIZE)" '
    $1 == "present" { pages += $2 }
    END { gib = pages * page_size / 1024^3; print (gib <= 0.5 ? 0.5 : int(gib) + (gib > int(gib))) }
  ' "${SPRINTERS_ZONEINFO_FILE:-/proc/zoneinfo}"
}

# Print the size in bytes at the start of the last line in GiB, rounded to one decimal, or "none" without any lines
gib() {
  awk '{ gib = sprintf("%.1f", $1 / 1024^3) } END { sub(/\.0$/, "", gib); print (NR ? gib " GiB" : "none") }'
}

# ImageVersion comes from /etc/environment, which entrypoint.sh exports
detail="https://sprinters.sh
Image    : ${ImageVersion:-unknown}
vCPUs    : $(nproc)
RAM      : $(ram_gib) GiB
Root     : $(lsblk -n -d -o SIZE,MOUNTPOINTS,TYPE --bytes | grep disk | grep -v -e SWAP -e / | gib)
Swap     : $(lsblk -n -d -o SIZE,MOUNTPOINTS --bytes | grep SWAP | gib)
Temp     : $(lsblk -n -d -o SIZE,MOUNTPOINTS,TYPE --bytes | grep disk | grep / | gib)"

echo "[{\"group\":\"Powered by Sprinters\",\"detail\":\"$(json_escape "$detail")\"}]" > "$file"
