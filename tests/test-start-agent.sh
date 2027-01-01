#!/bin/bash
# start-agent.sh: points the runner to the agent, but only once that is listening. smoke.sh does so with the real ones.

mkdir -p /tmp/agent-runner/bin /tmp/stub-sudo
printf '#!/bin/bash\n[[ "$1" != --preserve-env=* ]] || shift\nexec "$@"\n' > /tmp/stub-sudo/sudo
chmod +x /tmp/stub-sudo/sudo
readonly worker=/tmp/agent-runner/bin/Runner.Worker.dll

# start_agent: with a runner that has the variable among similar ones
start_agent() {
  rm -f /dev/shm/sprinters-agent-url
  printf 'xACTIONS_CACHE_URL ACTIONS_RESULTS_URL ACTIONS_RUNTIME_URL' | iconv -t UTF-16LE > "$worker"
  (cd /tmp/agent-runner && PATH=/tmp/stub-sudo:$PATH CACHE_ACCESS_URL=http://secret AGENT_ADDRESS=127.0.0.1:8098 \
    /start-agent.sh > /tmp/agent.log 2>&1)
}
job_started() {
  : > /tmp/github_env
  GITHUB_ENV=/tmp/github_env /job-started.sh > /dev/null
  cat /tmp/github_env
}

mkdir /sprinters-agent
cat > /sprinters-agent/sprinters-agent <<'EOF'
#!/usr/bin/perl
use IO::Socket::INET;
open(my $log, ">>", "/tmp/agent-started"); print $log "$ENV{CACHE_ACCESS_URL}\n"; close($log);
sleep 1;
my $server = IO::Socket::INET->new(LocalAddr => $ENV{AGENT_ADDRESS}, Listen => 5, ReuseAddr => 1) or die;
while ($server->accept()) {}
EOF
chmod +x /sprinters-agent/sprinters-agent
start_agent
assert_eq "it succeeds once the agent listens" "0" "$?"
assert_eq "the agent gets its settings" "http://secret" "$(cat /tmp/agent-started)"
assert_eq "only the variable of the caches is renamed" "xACTIONS_CACHE_URL ACTIONS_RESULTS_ORL ACTIONS_RUNTIME_URL" \
  "$(iconv -f UTF-16LE "$worker")"
assert_eq "the steps of the job get the address of the agent" "ACTIONS_RESULTS_URL=http://127.0.0.1:8098/" "$(job_started)"
pkill -f /sprinters-agent
sleep 1.5
assert_eq "an agent that ended is started again" "2" "$(wc -l < /tmp/agent-started)"
pkill -f start-agent.sh
pkill -f /sprinters-agent

printf '#!/bin/bash\nexit 1\n' > /sprinters-agent/sprinters-agent
start_agent
assert_eq "it fails if the agent doesn't start" "1" "$?"
assert_eq "the runner then still uses GitHub's cache" "xACTIONS_CACHE_URL ACTIONS_RESULTS_URL ACTIONS_RUNTIME_URL" \
  "$(iconv -f UTF-16LE "$worker")"
assert_eq "and so do the steps of the job" "" "$(job_started)"
assert_eq "it isn't tried again" "" "$(pgrep -f start-agent.sh)"
rm -rf /sprinters-agent /tmp/agent-runner /tmp/agent-started /dev/shm/sprinters-*
