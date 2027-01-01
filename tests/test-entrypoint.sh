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


# Sprinters is unreachable, so that sending the boot event takes a while
rm /tmp/events
cp /publish-event.sh /tmp/publish-event.quick
printf '#!/bin/bash\n[ "$1" = runner-boot ] && sleep 5\necho "$1" >> /tmp/events\n' > /tmp/publish-event.slow
cat /tmp/publish-event.slow > /publish-event.sh
printf '#!/bin/bash\necho runner-started >> /tmp/events\nexec sleep 60\n' > /tmp/runner/run.sh
(cd /tmp/runner && JITCONFIG=dummy exec /entrypoint.sh >/dev/null 2>&1) &
entrypoint=$!
sleep 3
assert_eq "the runner doesn't wait for the boot event" "runner-started" "$(xargs < /tmp/events)"
sleep 3
assert_eq "the boot event is still sent" "runner-started runner-boot" "$(xargs < /tmp/events)"
kill -TERM "$entrypoint"
wait "$entrypoint" 2>/dev/null
cat /tmp/publish-event.quick > /publish-event.sh
rm /tmp/publish-event.quick /tmp/publish-event.slow

# The runner crashes during a job, without calling the job-completed hook
rm /tmp/events
printf '#!/bin/bash\n/usage.sh start\nexit 1\n' > /tmp/runner/run.sh
(cd /tmp/runner && JITCONFIG=dummy exec /entrypoint.sh >/dev/null 2>&1)
assert_eq "a crashed runner publishes a shutdown event" "runner-boot runner-shutdown" "$(xargs < /tmp/events)"
assert_eq "its shutdown event has all usage" '["cpu_usage","oom_kills","peak_usage"]' "$(jq -c keys /tmp/usage-runner-shutdown)"

# Like GitHub's runner: run.sh stops its helper with SIGINT on SIGTERM, and waits for it to report the job
cat > /tmp/runner/run.sh <<'EOF'
#!/bin/bash
set -m
trap 'kill -INT -$PID' INT TERM
./runner.sh &
PID=$!
wait $PID
trap - INT TERM
wait $PID
EOF
cat > /tmp/runner/runner.sh <<'EOF'
#!/bin/bash
trap 'echo runner-stopping >> /tmp/events; sleep 3; echo runner-stopped >> /tmp/events; exit 0' INT
for _ in $(seq "${JOB_SECONDS:-60}"); do sleep 1; done
echo job-finished >> /tmp/events
EOF
chmod +x /tmp/runner/*.sh
readonly deadline_file=/tmp/reclaim-deadline

# start_reclaimed <seconds until the deadline> <variables ...>: start the entrypoint and announce that its VM is reclaimed
start_reclaimed() {
  local seconds=$1
  shift
  rm -f /tmp/events "$deadline_file"
  (cd /tmp/runner && exec env JITCONFIG=dummy SPRINTERS_RECLAIM_DEADLINE_FILE="$deadline_file" "$@" /entrypoint.sh >/dev/null 2>&1) &
  entrypoint=$!
  sleep 2
  echo $(($(date +%s) + seconds)) > "$deadline_file"
  kill -TERM "$entrypoint"
}

started=$SECONDS
start_reclaimed 35 SPRINTERS_RUNNER_WEBHOOK=http://webhook
wait "$entrypoint" 2>/dev/null
elapsed=$((SECONDS - started))
assert_eq "a reclaimed runner is stopped before its shutdown event" \
  "runner-boot runner-reclaim runner-stopping runner-stopped runner-shutdown" "$(xargs < /tmp/events)"
# 2 until the notice, 5 until the cutoff and 3 to stop
assert_eq "a reclaimed runner is stopped 30 seconds before the deadline" "true" \
  "$([ "$elapsed" -ge 9 ] && [ "$elapsed" -le 14 ] && echo true || echo "${elapsed}s")"

start_reclaimed 60 SPRINTERS_RUNNER_WEBHOOK=http://webhook JOB_SECONDS=5
wait "$entrypoint" 2>/dev/null
assert_eq "a job can still finish before the cutoff" \
  "runner-boot runner-reclaim job-finished runner-shutdown" "$(xargs < /tmp/events)"

start_reclaimed 30 SPRINTERS_RUNNER_WEBHOOK=http://webhook
sleep 1.5
kill -TERM "$entrypoint"
wait "$entrypoint" 2>/dev/null
assert_eq "the VM's shutdown doesn't interrupt a runner being stopped" \
  "runner-boot runner-reclaim runner-stopping runner-stopped runner-shutdown" "$(xargs < /tmp/events)"

start_reclaimed 30 SPRINTERS_RUNNER_WEBHOOK=
sleep 3
assert_eq "a runner isn't stopped early without a webhook" "runner-boot" "$(xargs < /tmp/events)"
kill -TERM "$entrypoint"
wait "$entrypoint" 2>/dev/null
assert_eq "it is terminated when the VM shuts down" "runner-boot runner-shutdown" "$(xargs < /tmp/events)"

printf '#!/bin/bash\necho "$1" >> /tmp/events\n[ "$1" != runner-reclaim ]\n' > /tmp/publish-event.sh
cat /tmp/publish-event.sh > /publish-event.sh
start_reclaimed 30 SPRINTERS_RUNNER_WEBHOOK=http://webhook
sleep 3
assert_eq "a runner isn't stopped early if Sprinters doesn't know" "runner-boot runner-reclaim" "$(xargs < /tmp/events)"
kill -TERM "$entrypoint"
wait "$entrypoint" 2>/dev/null

# Whether the runner and the jobs it runs see the secret URL, and what start-agent.sh gets
mv /start-agent.sh /start-agent.sh.orig
printf '#!/bin/bash\necho "agent: $CACHE_ACCESS_URL" >> /tmp/events\nexit 1\n' > /start-agent.sh
chmod 555 /start-agent.sh
printf '#!/bin/bash\necho "runner: ${CACHE_ACCESS_URL-unset}" >> /tmp/events\n' > /tmp/runner/run.sh
rm /tmp/events
(cd /tmp/runner && JITCONFIG=dummy CACHE_ACCESS_URL=http://secret exec /entrypoint.sh >/dev/null 2>&1)
assert_contains "the agent gets the URL for access to the caches" "agent: http://secret" "$(cat /tmp/events)"
assert_contains "the runner starts without it, even if the agent doesn't" "runner: unset" "$(cat /tmp/events)"
rm /tmp/events
(cd /tmp/runner && JITCONFIG=dummy exec /entrypoint.sh >/dev/null 2>&1)
assert_not_contains "the agent isn't started for other jobs" "agent:" "$(cat /tmp/events)"
mv -f /start-agent.sh.orig /start-agent.sh

pkill -f "/tmp/runner|runner.sh" 2>/dev/null
rm -rf "$deadline_file" /tmp/publish-event.sh
pkill -f "usage.sh sample" 2>/dev/null
rm -f /dev/shm/sprinters-*
mv -f /publish-event.sh.orig /publish-event.sh
