#!/bin/sh
# Unit-test wrapper transaction without running router commands.
set -eu
ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
# Only source the function definitions, not dispatch.
sed '/^# Serialize mode changes/,$d' "$ROOT/scripts/proxy-mode-wrapper.sh" > "$T/functions"
. "$T/functions"
old="$T/mode7.json"
touch "$old"
SERVICE=mock_service
V6=mock_v6
mock_service() { case "$1" in stop) running=0;; restart) running=1;; esac; }
mock_v6() { return 0; }
uci() {
    [ "$1" != -q ] || shift
    case "$1" in
        get) case "$2" in "$UCI_KEY") [ -n "$config" ] && echo "$config";; sing-box.main.enabled) echo "$enabled";; esac;;
        set) case "$2" in "$UCI_KEY="*) config="${2#*=}";; sing-box.main.enabled=*) enabled="${2#*=}";; esac;;
        delete) case "$2" in "$UCI_KEY") config='';; sing-box.main.enabled) enabled='';; esac;;
        commit) :;;
    esac
}
nft() { return 1; }
pgrep() { return 1; } # Reproduce SK-D847N false negative.
pidof() { [ "$1" = sing-box ] && [ "$running" = 1 ]; }
is_v6_mode() { return 1; }
v6_clear() { return 0; }
sleep() { :; }
switch_safely() {
    SWITCH_TOUCHED=1
    config="$T/mode9.json"; enabled=1; running=0
    return 1
}
config=''; enabled=0; running=0
rc=0; switch_transaction 9 || rc=$?
[ "$rc" = 1 ] && [ -z "$config" ] && [ "$enabled" = 0 ] && [ "$running" = 0 ]
config="$old"; enabled=1; running=1
rc=0; switch_transaction 9 || rc=$?
[ "$rc" = 1 ] && [ "$config" = "$old" ] && [ "$enabled" = 1 ] && [ "$running" = 1 ]
switch_safely() { return 1; }
config="$old"; enabled=1; running=1
rc=0; switch_transaction 9 || rc=$?
[ "$rc" = 1 ] && [ "$config" = "$old" ] && [ "$running" = 1 ]
echo 'Switch rollback regression passed'

# Validate watchdog selection against NUL-delimited argv, independent of pgrep.
mkdir -p "$T/proc/123"
sed -n '/^running_config() {/,/^}/p' "$ROOT/scripts/ipv6-watchdog.sh" |
    sed 's#"/proc/#"$T/proc/#g' > "$T/watchdog-functions"
. "$T/watchdog-functions"
pidof() { [ "$1" = sing-box ] && printf '%s\n' 123; }
printf '/usr/bin/sing-box\000run\000-c\000/etc/sing-box/mode9.json\000-D\000/usr/share/sing-box\000' > "$T/proc/123/cmdline"
running_config /etc/sing-box/mode9.json
if running_config /etc/sing-box/mode99.json; then exit 1; fi
printf '/usr/bin/sing-box\000check\000-c\000/etc/sing-box/mode9.json\000' > "$T/proc/123/cmdline"
if running_config /etc/sing-box/mode9.json; then exit 1; fi
rm -f "$T/proc/123/cmdline"
if running_config /etc/sing-box/mode9.json; then exit 1; fi
echo 'Watchdog process identity regression passed'
