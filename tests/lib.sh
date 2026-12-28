#!/bin/bash
# Minimal assertion helpers, sourced by in-container.sh before each test file.

failures=0

pass() { echo "  ok   $*"; }
fail() { echo "  FAIL $*"; failures=$((failures + 1)); }

# assert_eq <description> <expected> <actual>
assert_eq() {
  if [ "$2" = "$3" ]; then pass "$1"; else fail "$1: expected '$2', got '$3'"; fi
}

# assert_contains <description> <needle> <haystack>
assert_contains() {
  if [[ "$3" == *"$2"* ]]; then pass "$1"; else fail "$1: '$2' not found in '$3'"; fi
}

# assert_not_contains <description> <needle> <haystack>
assert_not_contains() {
  if [[ "$3" != *"$2"* ]]; then pass "$1"; else fail "$1: '$2' unexpectedly found in '$3'"; fi
}

# assert_json <description> <text>
assert_json() {
  if jq -e . >/dev/null 2>&1 <<< "$2"; then pass "$1"; else fail "$1: invalid JSON: $2"; fi
}

# Replace curl with a stub that records the payload it was asked to send (the value after -d) in $CURL_PAYLOAD
stub_curl() {
  export CURL_PAYLOAD=/tmp/curl-payload
  rm -f "$CURL_PAYLOAD"
  mkdir -p /tmp/stub-bin
  cat > /tmp/stub-bin/curl <<'EOF'
#!/bin/bash
while [ $# -gt 0 ]; do
  if [ "$1" = "-d" ]; then printf '%s' "$2" > "$CURL_PAYLOAD"; fi
  shift
done
echo 200
EOF
  chmod +x /tmp/stub-bin/curl
  export PATH=/tmp/stub-bin:$PATH
}

# assert_ge <description> <minimum> <actual>
assert_ge() {
  if [[ "$3" =~ ^[0-9]+$ ]] && [ "$3" -ge "$2" ]; then pass "$1"; else fail "$1: expected >= $2, got '$3'"; fi
}
