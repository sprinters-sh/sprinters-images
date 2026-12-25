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

# lshw prints sizes below 1 GiB in MiB
mkdir -p /tmp/lshw-bin
printf '#!/bin/bash\necho "/0/0  memory  $LSHW_SIZE System Memory"\n' > /tmp/lshw-bin/lshw
printf '#!/bin/bash\nexec "$@"\n' > /tmp/lshw-bin/sudo
chmod +x /tmp/lshw-bin/*
for size in "512MiB 0.5" "440MiB 0.43" "16GiB 16" "1536GiB 1536"; do
  LSHW_SIZE=${size% *} PATH=/tmp/lshw-bin:$PATH /setup-info.sh /tmp/setup_info
  assert_contains "${size% *} of RAM are shown in GiB" "RAM      : ${size#* } GiB" "$(jq -r '.[0].detail' /tmp/setup_info)"
done
