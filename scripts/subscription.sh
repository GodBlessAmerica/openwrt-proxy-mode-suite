#!/bin/sh
# Authenticated local administrator only. Never persist or echo subscription URLs.
set -u
umask 077
DIR=/etc/sing-box
PM=/usr/bin/proxy-mode
BOOTSTRAP=/usr/libexec/proxy-mode-dns-bootstrap
MAX=524288

valid_job() {
    case "$1" in
        /tmp/proxy-mode-subscription.??????) ;;
        *) return 1 ;;
    esac
    case "${1##*.}" in *[!a-zA-Z0-9]*) return 1;; esac
    [ -d "$1" ] && [ ! -L "$1" ]
}
report() {
    printf '%s\t%s\n' "$1" "$2" > "$job/status.new" &&
        mv -f "$job/status.new" "$job/status"
}
fail() { report error "$1"; exit 1; }

start() {
    name="$1"; url="$2"
    [ "${#name}" -le 80 ] && [ "${#url}" -le 4096 ] || { echo 'Input too long'; return 1; }
    case "$url" in https://?*) ;; *) echo 'HTTPS subscription URL required'; return 1;; esac
    # curl config syntax: forbid whitespace, control characters, quotes and backslashes.
    case "$url" in *[[:space:][:cntrl:]]*|*'"'*|*\\*) echo 'Invalid URL characters'; return 1;; esac
    command -v curl >/dev/null || { echo 'curl is required'; return 1; }
    job="$(mktemp -d /tmp/proxy-mode-subscription.XXXXXX)" || return 1
    printf '%s' "$url" > "$job/url" || return 1
    printf '%s' "$name" > "$job/name" || return 1
    report working 'Downloading subscription' || return 1
    # Close RPC pipes immediately; downloads and IPv6 readiness may exceed RPC timeout.
    (trap '' HUP; exec "$0" worker "$job") </dev/null >/dev/null 2>&1 &
    printf '%s\n' "${job##*.}"
}

worker() {
    job="$1"; valid_job "$job" || exit 1
    stage=''
    trap 'rm -f "$job/url" "$job/name" "$job/download" "$job/status.new"; [ -z "$stage" ] || rm -f "$stage"' EXIT
    trap 'report error "Subscription interrupted"; exit 1' INT TERM
    # Keep the URL out of curl argv, verbose logs, and persistent mode metadata.
    url="$(cat "$job/url")" || fail 'Missing subscription URL'
    name="$(cat "$job/name")" || fail 'Missing name'
    rm -f "$job/url" "$job/name"
    if ! (ulimit -f 1024 || exit 1; printf 'url = "%s"\n' "$url" |
        curl -q --config - --fail --silent --location --max-redirs 3 \
        --proto '=https' --proto-redir '=https' --connect-timeout 8 --max-time 25 \
        --max-filesize "$MAX" --user-agent 'sing-box' --output "$job/download") >/dev/null 2>&1; then
        fail 'HTTPS download failed (network, TLS, HTTP status or size limit)'
    fi
    unset url
    [ "$(wc -c < "$job/download")" -le "$MAX" ] || fail 'Subscription exceeds 512 KiB'
    report working 'Validating sing-box JSON'
    # Only full router profiles. Do not guess routing or convert Clash / base64 lists.
    # Exclude LAN management subnets on the TUN, preserving all existing exclusions.
    lan="$(ip -4 route show dev br-lan scope link 2>/dev/null | awk '$1 ~ /^[0-9]+[.][0-9]+[.][0-9]+[.][0-9]+\/[0-9]+$/ && $1 != "default" {print $1}' | sort -u)"
    [ -n "$lan" ] || fail 'Cannot identify br-lan IPv4 network; automatic switch refused'
    mkdir -p "$DIR" || fail 'Cannot create mode directory'
    stage="$(mktemp "$DIR/.subscription.XXXXXX")" || fail 'Cannot create temporary config'
    if ! jq -e -s --arg lan "$lan" '
      if length != 1 then error("one JSON object required") else .[0] end |
      if type != "object" then error("object required") else . end |
      if (.inbounds | type) != "array" or (.outbounds | type) != "array" or
         (.outbounds | length) == 0 or
         ([.inbounds[] | select(.type == "tun" and .auto_route == true and .auto_redirect == true)] | length) != 1
      then error("complete TUN profile required") else . end |
      .inbounds |= map(if .type == "tun" then
        .route_exclude_address = (((.route_exclude_address // []) |
          if type == "string" then [.] elif type == "array" then . else error("unsupported exclusions") end) +
          ($lan | split("\n") | map(select(length > 0))) | unique)
        else . end)
    ' "$job/download" > "$stage" 2>/dev/null; then
        fail 'Expected a complete sing-box TUN JSON (auto_route and auto_redirect); Clash/base64/node links are not supported'
    fi
    rm -f "$job/download"
    "$BOOTSTRAP" "$stage" >/dev/null 2>&1 && sing-box check -c "$stage" >/dev/null 2>&1 ||
        fail 'sing-box validation failed; existing modes unchanged'
    # A hard link on the same filesystem claims a free filename without overwrite.
    # Do not replace a pre-existing mode, even if another import is running.
    id=1
    while [ "$id" -le 999 ]; do
        target="$DIR/mode$id.json"
        if [ ! -e "$target" ] && [ ! -L "$target" ] && ln "$stage" "$target" 2>/dev/null; then break; fi
        id=$((id+1))
    done
    [ "$id" -le 999 ] || fail 'No free mode slot or storage unavailable'
    rm -f "$stage"; stage=''
    clean="$(printf '%s' "$name" | tr '\r\n\t' '   ')"
    [ -n "$clean" ] || clean="Subscription $id"
    if ! (uci set "proxy-mode.mode$id=mode" &&
          uci set "proxy-mode.mode$id.name=$clean" && uci commit proxy-mode) >/dev/null 2>&1; then
        fail "Mode $id saved, but naming failed; switch manually"
    fi
    report working "Mode $id saved; switching and checking network"
    "$PM" "$id" >/dev/null 2>&1
    rc=$?
    case "$rc" in
        0) report success "Mode $id saved and activated";;
        2) fail "Mode $id saved; activation and rollback did not fully succeed. Use LAN SSH to check service status";;
        *) fail "Mode $id saved; activation failed. Previous state retained or restored. Check upstream connectivity";;
    esac
}

case "${1:-}" in
    start) [ "$#" -eq 3 ] || exit 2; start "$2" "$3";;
    status) [ "$#" -eq 2 ] || exit 2; job="/tmp/proxy-mode-subscription.$2"; valid_job "$job" || exit 2; cat "$job/status";;
    worker) [ "$#" -eq 2 ] || exit 2; worker "$2";;
    *) exit 2;;
esac
