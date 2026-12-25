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

# Convert a size printed by lshw, like 16GiB or 512MiB, to GiB
to_gib() {
  awk '{ print int((/MiB/ ? $1 / 1024 : $1) * 100 + 0.5) / 100 }'
}

# ImageVersion comes from /etc/environment, which entrypoint.sh exports
detail="https://sprinters.sh
Image    : ${ImageVersion:-unknown}
vCPUs    : $(nproc)
RAM      : $(sudo lshw -short -C memory 2>/dev/null | grep -i "system memory" | awk '{print $3}' | to_gib) GiB
Root     : $(lsblk -n -d -o SIZE,MOUNTPOINTS,TYPE --bytes | grep disk | grep -v -e SWAP -e / | tail -n 1 | awk '{print $1/1024^3}') GiB
Swap     : $(lsblk -n -d -o SIZE,MOUNTPOINTS --bytes | grep SWAP | awk '{print $1/1024^3}') GiB
Temp     : $(lsblk -n -d -o SIZE,MOUNTPOINTS,TYPE --bytes | grep disk | grep / | awk '{print $1/1024^3}') GiB"

echo "[{\"group\":\"Powered by Sprinters\",\"detail\":\"$(json_escape "$detail")\"}]" > "$file"
