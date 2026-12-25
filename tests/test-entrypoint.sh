#!/bin/bash
# entrypoint.sh: the events it publishes when it is terminated

mv /publish-event.sh /publish-event.sh.orig
printf '#!/bin/bash\necho "$1" >> /tmp/events\n' > /publish-event.sh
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

pkill -f "usage.sh sample" 2>/dev/null
mv -f /publish-event.sh.orig /publish-event.sh
