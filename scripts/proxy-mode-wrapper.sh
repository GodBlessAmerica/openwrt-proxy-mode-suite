#!/bin/sh

CORE="/usr/libexec/proxy-mode-core"
SERVICE="/etc/init.d/sing-box"
UCI_KEY="sing-box.main.conffile"
HEALTH_HOST="openwrt.org"
WAIT_SECONDS=45

is_ipv4() {
    printf '%s\n' "$1" | grep -Eq '^([0-9]{1,3}\.){3}[0-9]{1,3}$'
}

configured_ifaces() {
    uci -q get sing-box.main.ifaces 2>/dev/null || true
}

iface_is_up() {
    iface="$1"
    [ -n "$iface" ] || return 1
    [ "$(ubus call "network.interface.$iface" status 2>/dev/null | jsonfilter -e '@.up' 2>/dev/null)" = "true" ]
}

upstream_ready() {
    ip -4 route 2>/dev/null | grep -q '^default ' || return 1
    ifaces="$(configured_ifaces)"
    [ -n "$ifaces" ] || return 0
    for iface in $ifaces; do
        iface_is_up "$iface" && return 0
    done
    return 1
}

wait_upstream() {
    waited=0
    while [ "$waited" -lt "$WAIT_SECONDS" ]; do
        upstream_ready && return 0
        sleep 1
        waited=$((waited + 1))
    done
    return 1
}

dns_healthy() {
    upstream_ready || return 1
    nslookup "$HEALTH_HOST" 127.0.0.1 >/dev/null 2>&1
}

mode_number_from_config() {
    basename -- "$1" 2>/dev/null | sed -n 's/^mode\([0-9][0-9]*\)\(-ipv6-block\)\{0,1\}\.json$/\1/p'
}

enable_service() {
    [ "$(uci -q get sing-box.main.enabled 2>/dev/null)" = "1" ] || {
        uci set sing-box.main.enabled='1'
        uci commit sing-box
    }
    # Proxy Mode owns boot sequencing; keep the official service disabled from
    # unconditional rc.d boot while still using its start/restart implementation.
    "$SERVICE" disable >/dev/null 2>&1 || true
}

sync_route_exclude_for_mode() {
    number="$1"
    base="/etc/sing-box/mode${number}.json"
    [ -f "$base" ] || return 0

    server="$(jsonfilter -i "$base" -e '@.outbounds[0].server' 2>/dev/null)"
    is_ipv4 "$server" || return 0
    expected="${server}/32"

    if grep -Eq '"route_exclude_address"[[:space:]]*:[[:space:]]*\[[[:space:]]*"([0-9]{1,3}\.){3}[0-9]{1,3}/32"[[:space:]]*\]' "$base"; then
        current="$(sed -n 's/.*"route_exclude_address"[[:space:]]*:[[:space:]]*\[[[:space:]]*"\([0-9.]*\/32\)"[[:space:]]*\].*/\1/p' "$base" | head -n1)"
        [ "$current" = "$expected" ] && return 0
        tmp="${base}.route.$$"
        sed "s#\(\"route_exclude_address\"[[:space:]]*:[[:space:]]*\)\[[[:space:]]*\"[0-9.]*\/32\"[[:space:]]*\]#\1[\"$expected\"]#" "$base" > "$tmp" || return 1
        if sing-box check -c "$tmp" >/dev/null 2>&1; then
            chmod 600 "$tmp"
            mv "$tmp" "$base"
            rm -f "/etc/sing-box/mode${number}-ipv6-block.json"
            echo "路由排除已同步：${current:-未设置} → $expected"
        else
            rm -f "$tmp"
            echo "警告：自动同步 route_exclude_address 后配置校验失败，已保留原文件。" >&2
            return 1
        fi
    fi
}

show_health() {
    ifaces="$(configured_ifaces)"
    if upstream_ready; then
        echo "上游网络：正常（${ifaces:-default route}）"
        default_route="$(ip -4 route 2>/dev/null | grep '^default ' | head -n1)"
        [ -n "$default_route" ] && echo "默认路由：$default_route"
        if dns_healthy; then
            echo "DNS 健康：正常"
        else
            echo "DNS 健康：异常（本机 127.0.0.1:53 无法解析 $HEALTH_HOST）"
        fi
    else
        echo "上游网络：未就绪（等待 ${ifaces:-默认路由}）"
        echo "DNS 健康：未检测"
    fi

    current="$(uci -q get "$UCI_KEY" 2>/dev/null)"
    number="$(mode_number_from_config "$current")"
    [ -n "$number" ] || return 0
    base="/etc/sing-box/mode${number}.json"
    [ -f "$base" ] || return 0
    server="$(jsonfilter -i "$base" -e '@.outbounds[0].server' 2>/dev/null)"
    if is_ipv4 "$server"; then
        expected="${server}/32"
        exclude="$(sed -n 's/.*"route_exclude_address"[[:space:]]*:[[:space:]]*\[[[:space:]]*"\([0-9.]*\/32\)"[[:space:]]*\].*/\1/p' "$base" | head -n1)"
        if [ -n "$exclude" ] && [ "$exclude" != "$expected" ]; then
            echo "路由排除：异常（当前 $exclude，应为 $expected）"
        elif [ -n "$exclude" ]; then
            echo "路由排除：正常（$exclude）"
        fi
    fi
}


V6=/usr/libexec/proxy-mode-ipv6-upstream
is_v6_mode() {
    case "$(jsonfilter -i "$1" -e '@.outbounds[0].server' 2>/dev/null)" in *:*) return 0;; *) return 1;; esac
}
v6_bootstrap() {
    "$V6" bootstrap >/dev/null 2>&1 || true
}
v6_wait_route() {
    # Do not stop the current proxy while waiting for the upstream.
    v6_bootstrap
    endpoint="$(jsonfilter -i "$1" -e '@.outbounds[0].server' 2>/dev/null)"
    tries=0
    while [ "$tries" -lt 30 ]; do
        for src in $(ip -6 addr show scope global | awk '/inet6 [23]/{if ($0 !~ /tentative|dadfailed|deprecated/) {split($2,a,"/");print a[1]}}'); do
            ip -6 route get "$endpoint" from "$src" >/dev/null 2>&1 && return 0
        done
        v6_bootstrap
        sleep 1
        tries=$((tries+1))
    done
    echo "IPv6 upstream route unavailable; check DHCPv6 uplink (wan6/wwan6)." >&2
    return 1
}
v6_apply() {
    i=0
    while [ "$i" -lt 15 ]; do
        "$V6" "$1" apply 2>/dev/null && return 0
        sleep 1
        i=$((i+1))
    done
    return 1
}
v6_clear() {
    if nft list table inet proxy_mode_v6 >/dev/null 2>&1; then
        nft delete table inet proxy_mode_v6
    fi
}
v6_restart() {
    cfg="$1"
    [ "$(uci -q get sing-box.main.ipv6_mode)" != block ] || {
        echo "IPv6 upstream requires allow policy; independent LAN IPv6 guard remains active." >&2
        return 1
    }
    # IPv4-only TUN must not prefer unreachable IPv6 destinations.
    if [ "$(jsonfilter -i "$cfg" -e '@.dns.strategy' 2>/dev/null)" != ipv4_only ]; then
        (
            umask 077
            tmp="$(mktemp "$cfg.dns.XXXXXX")" || exit 1
            trap 'rm -f "$tmp"' EXIT
            jq '.dns.strategy = "ipv4_only"' "$cfg" > "$tmp" &&
            sing-box check -c "$tmp" >/dev/null &&
            cp -p "$cfg" "$cfg.before-ipv6-dns" &&
            chmod 600 "$cfg.before-ipv6-dns" "$tmp" &&
            mv "$tmp" "$cfg"
        ) || return 1
    fi
    sing-box check -c "$cfg" >/dev/null || return 1
    "$V6" "$cfg" guard || return 1
    enable_service || return 1
    uci set "$UCI_KEY=$cfg" && uci commit sing-box || return 1
    "$SERVICE" restart || return 1
    v6_apply "$cfg" || return 1
    sleep 5
    "$V6" "$cfg" guard && v6_apply "$cfg" || return 1
    pidof sing-box >/dev/null 2>&1 || { echo "IPv6 upstream: sing-box process not running." >&2; return 1; }
    dns_healthy || { echo "IPv6 upstream: DNS or uplink health check failed." >&2; return 1; }
    return 0
}
v6_switch() {
    target="$1"
    [ "$(uci -q get sing-box.main.ipv6_mode)" != block ] || { echo "IPv6 upstream requires allow policy." >&2; return 1; }
    v6_wait_route "$target" || return 1
    SWITCH_TOUCHED=1
    if v6_restart "$target"; then
        echo "IPv6 upstream started; independent LAN IPv6 guard active."
        return 0
    fi
    echo "IPv6 upstream failed." >&2
    return 1
}

recover_current() {
    active="$(uci -q get "$UCI_KEY" 2>/dev/null)"
    if is_v6_mode "$active"; then v6_restart "$active"; return $?; fi
    if ! wait_upstream; then
        echo "上游网络在 ${WAIT_SECONDS}s 内未就绪，暂不重启代理。" >&2
        return 1
    fi
    current="$(uci -q get "$UCI_KEY" 2>/dev/null)"
    number="$(mode_number_from_config "$current")"
    [ -n "$number" ] || { echo "当前没有已配置模式，跳过恢复。"; return 0; }
    sync_route_exclude_for_mode "$number"
    enable_service || return 1
    "$CORE" restart || return 1
    v6_bootstrap
    sleep 2
    if dns_healthy; then
        echo "代理已在上游网络就绪后恢复。"
        return 0
    fi
    echo "代理已启动，但 DNS 健康检查失败。" >&2
    return 1
}

switch_safely() {
    number="$1"
    target="/etc/sing-box/mode$number.json"
    if is_v6_mode "$target"; then v6_switch "$target"; return $?; fi
    if ! wait_upstream; then
        echo "错误：上游网络尚未就绪，取消模式切换。" >&2
        return 1
    fi

    sync_route_exclude_for_mode "$number" || return 1
    SWITCH_TOUCHED=1
    enable_service || return 1
    "$CORE" "$number" || return 1
    v6_bootstrap
    sleep 2

    if dns_healthy; then
        v6_clear
        return $?
    fi

    echo "错误：新模式启动后 DNS 健康检查失败。" >&2
    return 1
}

# Restore the pre-switch selection and service state, including first-ever switch.
switch_transaction() {
    saved_config="$(uci -q get "$UCI_KEY" 2>/dev/null)"
    saved_enabled="$(uci -q get sing-box.main.enabled 2>/dev/null)"
    saved_running=0; saved_guard=0
    pidof sing-box >/dev/null 2>&1 && saved_running=1
    nft list table inet proxy_mode_v6 >/dev/null 2>&1 && saved_guard=1
    SWITCH_TOUCHED=0
    if switch_safely "$1"; then return 0; fi
    [ "$SWITCH_TOUCHED" = 1 ] || return 1
    echo "模式切换失败，恢复切换前状态。" >&2
    ok=1
    "$SERVICE" stop >/dev/null 2>&1 || ok=0
    if [ -n "$saved_config" ]; then
        uci set "$UCI_KEY=$saved_config" || ok=0
    else
        uci -q delete "$UCI_KEY" || true
    fi
    if [ -n "$saved_enabled" ]; then
        uci set "sing-box.main.enabled=$saved_enabled" || ok=0
    else
        uci -q delete sing-box.main.enabled || true
    fi
    uci commit sing-box || ok=0
    if [ "$saved_running" = 1 ]; then
        if [ -n "$saved_config" ] && [ -f "$saved_config" ]; then
            if is_v6_mode "$saved_config"; then
                v6_restart "$saved_config" || ok=0
            else
                "$SERVICE" restart || ok=0
                sleep 3
            fi
            pidof sing-box >/dev/null 2>&1 || ok=0
        else
            ok=0
        fi
    fi
    if [ "$saved_guard" = 0 ]; then
        v6_clear || ok=0
    elif [ -n "$saved_config" ] && [ -f "$saved_config" ] && is_v6_mode "$saved_config"; then
        "$V6" "$saved_config" guard >/dev/null 2>&1 || ok=0
    else
        # An unknown prior guard must not be removed automatically.
        ok=0
    fi
    if [ "$ok" = 1 ]; then
        echo "已恢复切换前配置和服务状态。" >&2
        return 1
    fi
    echo "警告：回滚未完全成功，请检查服务状态。" >&2
    return 2
}

# Serialize mode changes with watchdog reconciliation.
case "${1:-}" in
    status|health|ipv6-test|log|follow) ;;
    *)
        n=0
        while ! mkdir /tmp/proxy-mode-switch.lock 2>/dev/null; do
            n=$((n+1))
            [ "$n" -lt 30 ] || { echo "Proxy mode busy" >&2; exit 1; }
            sleep 1
        done
        trap 'rmdir /tmp/proxy-mode-switch.lock 2>/dev/null || true' EXIT
        trap 'exit 130' INT
        trap 'exit 143' TERM
        ;;
esac

case "${1:-}" in
    ipv6-test)
        exec /usr/libexec/proxy-mode-ipv6-test
        ;;
    ipv6)
        active="$(uci -q get "$UCI_KEY" 2>/dev/null)"
        if is_v6_mode "$active"; then
            case "${2:-status}" in
                block|allow|status) echo "IPv6 upstream: LAN IPv6 blocked by independent guard; upstream endpoint allowed."; nft list table inet proxy_mode_v6 >/dev/null 2>&1; exit $?;;
            esac
        fi
        "$CORE" "$@"
        ;;
    status)
        if nft list table inet proxy_mode_v6 >/dev/null 2>&1; then echo "IPv6 upstream guard: active"; fi
        if [ -z "$(uci -q get "$UCI_KEY" 2>/dev/null)" ]; then
            "$CORE" status | sed 's/^当前模式：未知模式$/当前模式：未配置/'
        else
            "$CORE" status
        fi
        show_health
        ;;
    health)
        show_health
        dns_healthy
        ;;
    recover)
        recover_current
        ;;
    start|restart)
        active="$(uci -q get "$UCI_KEY" 2>/dev/null)"
        if is_v6_mode "$active"; then v6_restart "$active"; exit $?; fi
        if ! wait_upstream; then
            echo "错误：上游网络在 ${WAIT_SECONDS}s 内未就绪。" >&2
            exit 1
        fi
        current="$(uci -q get "$UCI_KEY" 2>/dev/null)"
        number="$(mode_number_from_config "$current")"
        [ -n "$number" ] || { echo "错误：当前没有已配置模式。" >&2; exit 1; }
        sync_route_exclude_for_mode "$number"
        enable_service || exit 1
        "$CORE" "$1" || exit $?
        v6_bootstrap
        ;;
    ''|*[!0-9]*)
        "$CORE" "$@"
        ;;
    *)
        switch_transaction "$1"
        ;;
esac
