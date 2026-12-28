#!/bin/sh
# Host-side regression: no real network, router storage, or service changes.
set -eu
ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin" "$T/modes" "$T/jobs"
export TEST_ROOT="$T"
export PATH="$T/bin:$PATH"
sed -e "s|/etc/sing-box|$T/modes|g" \
    -e "s|/usr/bin/proxy-mode|$T/bin/proxy-mode|g" \
    -e "s|/usr/libexec/proxy-mode-dns-bootstrap|$T/bin/bootstrap|g" \
    -e "s|/tmp/proxy-mode-subscription|$T/jobs/proxy-mode-subscription|g" \
    "$ROOT/scripts/subscription.sh" > "$T/subscription"
cat > "$T/bin/curl" <<'EOF'
#!/bin/sh
set -eu
cat > "$TEST_ROOT/request"
while [ "$#" -gt 0 ]; do
    if [ "$1" = --output ]; then shift; out="$1"; fi
    shift
done
[ "${FAIL_DOWNLOAD:-0}" = 0 ] || exit 22
cp "$TEST_ROOT/fixture" "$out"
EOF
cat > "$T/bin/ip" <<'EOF'
#!/bin/sh
[ "${NO_LAN:-0}" = 0 ] && echo '192.168.50.0/24 proto kernel src 192.168.50.1'
EOF
cat > "$T/bin/proxy-mode" <<'EOF'
#!/bin/sh
printf '%s\n' "$1" >> "$TEST_ROOT/activated"
exit "${SWITCH_RC:-0}"
EOF
cat > "$T/bin/sing-box" <<'EOF'
#!/bin/sh
[ "${INVALID_SING_BOX:-0}" = 0 ]
EOF
printf '#!/bin/sh\nexit 0\n' > "$T/bin/uci"
cp "$T/bin/uci" "$T/bin/bootstrap"
chmod +x "$T/subscription" "$T/bin/"*
cat > "$T/valid" <<'EOF'
{"inbounds":[{"type":"tun","auto_route":true,"auto_redirect":true,"route_exclude_address":["203.0.113.7/32"]}],"outbounds":[{"type":"direct","tag":"direct"}]}
EOF
cp "$T/valid" "$T/fixture"
printf 'original\n' > "$T/modes/mode1.json"
run_job() {
    job="$("$T/subscription" start 'Test subscription' 'https://example.invalid/test?token=FAKE')"
    n=0
    while [ "$n" -lt 100 ]; do
        result="$("$T/subscription" status "$job")"
        case "$result" in working*) ;; *) printf '%s\n' "$result"; return 0;; esac
        n=$((n+1)); sleep 0.05
    done
    echo 'Job timed out' >&2; return 1
}
if "$T/subscription" start test 'http://example.invalid'; then exit 1; fi
if "$T/subscription" start test 'https://example.invalid/"bad'; then exit 1; fi
run_job | grep '^success'
[ "$(cat "$T/modes/mode1.json")" = original ]
[ "$(cat "$T/activated")" = 2 ]
jq -e '.inbounds[0].route_exclude_address | index("192.168.50.0/24") != null and index("203.0.113.7/32") != null' "$T/modes/mode2.json" >/dev/null
[ "$(stat -c %a "$T/modes/mode2.json")" = 600 ]
[ -z "$(find "$T/jobs" -name url -o -name download)" ]
echo 'not JSON' > "$T/fixture"
run_job | grep '^error'
[ ! -e "$T/modes/mode3.json" ]
cp "$T/valid" "$T/fixture"
export FAIL_DOWNLOAD=1
run_job | grep '^error'
unset FAIL_DOWNLOAD
export INVALID_SING_BOX=1
run_job | grep '^error'
unset INVALID_SING_BOX
export NO_LAN=1
run_job | grep '^error'
unset NO_LAN
[ ! -e "$T/modes/mode3.json" ]
export SWITCH_RC=2
run_job | grep 'rollback did not fully succeed'
[ -f "$T/modes/mode3.json" ]
[ "$(tail -n1 "$T/activated")" = 3 ]
echo 'Subscription regression passed'
