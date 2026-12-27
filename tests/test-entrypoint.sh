#!/bin/bash
# entrypoint.sh: the events it publishes when it is terminated

mv /publish-event.sh /publish-event.sh.orig
printf '#!/bin/bash\necho "$1" >> /tmp/events\necho "{$2}" > /tmp/usage-$1\n' > /publish-event.sh
chmod 555 /publish-event.sh
mkdir -p /tmp/runner
printf '#!/bin/bash\nexec sleep 60\n' > /tmp/runner/run.sh
chmod +x /tmp/runner/run.sh

(cd /tmp/runner && JITCONFIG=dummy exec /entrypoint.sh >/dev/null 2>&1) &
entrypoint=$!
sleep 3
kill -TERM "$entrypoint"
wait "$entrypoint" 2>/dev/null
assert_eq "terminating publishes a single shutdown event" "runner-boot runner-shutdown" "$(xargs < /tmp/events)"
assert_eq "the shutdown event has the peak usage" "true" "$(jq 'has("peak_usage")' /tmp/usage-runner-shutdown)"


# The runner crashes during a job, without calling the job-completed hook
rm /tmp/events
printf '#!/bin/bash\n/usage.sh start\nexit 1\n' > /tmp/runner/run.sh
(cd /tmp/runner && JITCONFIG=dummy exec /entrypoint.sh >/dev/null 2>&1)
assert_eq "a crashed runner publishes a shutdown event" "runner-boot runner-shutdown" "$(xargs < /tmp/events)"
assert_eq "its shutdown event has all usage" '["cpu_usage","oom_kills","peak_usage"]' "$(jq -c keys /tmp/usage-runner-shutdown)"

pkill -f "usage.sh sample" 2>/dev/null
rm -f /dev/shm/sprinters-*
mv -f /publish-event.sh.orig /publish-event.sh
