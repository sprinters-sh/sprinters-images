#!/bin/bash
# publish-event.sh: the event payload sent to the Sprinters webhook

stub_curl

output=$(/publish-event.sh job-started)
assert_contains "events are skipped without a webhook" "Skipping event publishing" "$output"
assert_eq "nothing is sent without a webhook" "false" "$([ -f "$CURL_PAYLOAD" ] && echo true || echo false)"

SPRINTERS_RUNNER_WEBHOOK=http://webhook GITHUB_RUN_ID=42 RUNNER_NAME=runner-1 /publish-event.sh job-started
payload=$(cat "$CURL_PAYLOAD")
assert_json "the payload is valid JSON" "$payload"
assert_eq "the payload has the event" "job-started" "$(jq -r .event <<< "$payload")"
assert_eq "the payload has numbers" "42" "$(jq .workflow_run_id <<< "$payload")"
assert_eq "the payload has strings" "runner-1" "$(jq -r .runner_name <<< "$payload")"
assert_eq "the payload has nulls for unset values" "null" "$(jq .repository_id <<< "$payload")"
assert_eq "the payload has no extra members by default" "false" "$(jq 'has("peak_usage")' <<< "$payload")"

SPRINTERS_RUNNER_WEBHOOK=http://webhook /publish-event.sh job-completed '"peak_usage":{"disks":[]}'
payload=$(cat "$CURL_PAYLOAD")
assert_json "the payload with extra members is valid JSON" "$payload"
assert_eq "the payload has the extra members" '{"disks":[]}' "$(jq -c .peak_usage <<< "$payload")"

# With the real curl, and a server that hangs on the first request, like connections do while Sprinters is deployed
cat > /tmp/server.pl <<'EOF'
use IO::Socket::INET;
my $server = IO::Socket::INET->new(LocalAddr => "127.0.0.1", LocalPort => 8099, Listen => 5, ReuseAddr => 1) or die;
my $hanging = $server->accept();
my $client = $server->accept();
my $length = 0;
while (my $line = <$client>) { $length = $1 if $line =~ /^Content-Length: (\d+)/i; last if $line eq "\r\n"; }
read($client, my $body, $length);
open(my $file, ">", "/tmp/received"); print $file $body; close($file);
print $client "HTTP/1.1 200 OK\r\nContent-Length: 0\r\nConnection: close\r\n\r\n";
EOF
# publish <event>: publish to the server with the real curl
publish() {
  PATH=/usr/bin:/bin SPRINTERS_RUNNER_WEBHOOK=http://127.0.0.1:8099 /publish-event.sh "$1"
}

perl /tmp/server.pl &
server=$!
sleep 1
publish runner-shutdown >/dev/null
assert_eq "a delivered event is reported as such" "0" "$?"
assert_eq "an event is sent again when the request hangs" "runner-shutdown" "$(jq -r .event /tmp/received 2>/dev/null)"
wait "$server" 2>/dev/null

rm -f /tmp/received
(sleep 3; exec perl -e 's/^my \$hanging.*\n//m, eval $_ for do { local (@ARGV, $/) = "/tmp/server.pl"; <> }') &
server=$!
publish job-completed >/dev/null
assert_eq "an event is sent again when the connection is refused" "job-completed" "$(jq -r .event /tmp/received 2>/dev/null)"
wait "$server" 2>/dev/null

started=$SECONDS
output=$(publish job-started)
elapsed=$((SECONDS - started))
assert_contains "giving up is reported" "event publishing failed" "$output"
assert_eq "it gives up after about 10 seconds" "true" "$([ "$elapsed" -ge 8 ] && [ "$elapsed" -le 11 ] && echo true || echo "${elapsed}s")"

sed 's/^my \$hanging.*//; s/200 OK/400 Bad Request/' /tmp/server.pl > /tmp/rejecting-server.pl
perl /tmp/rejecting-server.pl &
server=$!
sleep 1
started=$SECONDS
publish runner-reclaim >/dev/null
assert_eq "a rejected event is reported as an error" "1" "$?"
assert_eq "a rejected event isn't sent again" "true" "$([ $((SECONDS - started)) -le 2 ] && echo true || echo false)"
wait "$server" 2>/dev/null
