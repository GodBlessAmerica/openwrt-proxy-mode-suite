# Installation

For a sanitized, reusable wired/wireless IPv4 and IPv6 network setup on different devices, see [NETWORK-SETUP.md](NETWORK-SETUP.md). Apply only the matching scenario; no automatic network provisioning is performed by the suite.

## Reference environment

- OpenWrt 25.12.5
- target `mediatek/filogic`
- `aarch64_cortex-a53`
- RAX3000M reference router
- sing-box 1.13.18

The suite manages the official OpenWrt sing-box package; it does not replace it.

## Recommended fixed source installation / upgrade (v1.2.1)

Run as root over trusted LAN SSH, after reviewing the downloaded script:

```sh
curl -fL --retry 3 -o /tmp/proxy-mode-install.sh https://raw.githubusercontent.com/GodBlessAmerica/openwrt-proxy-mode-suite/stable/v1.2.1/install.sh && \
sh /tmp/proxy-mode-install.sh
```

The entry installs missing official dependencies (including curl for HTTPS subscriptions) and then runs the full suite installer. Existing private profiles remain in place; fresh systems without a managed mode remain unconfigured. The source installer records component backups at /root/proxy-mode-suite-backup-*; these are private and are not a fully tested automatic rollback. Do not upload them. A working WAN/WWAN IPv6 route is required for IPv6 upstream. The installer retrieves the exact runtime source commit `e45c9bde59320b35889dc6079a8c58c3dfb2a5b8` ([archive](https://github.com/GodBlessAmerica/openwrt-proxy-mode-suite/archive/e45c9bde59320b35889dc6079a8c58c3dfb2a5b8.tar.gz)), not the moving main branch. Expected output: `Installed OpenWrt Proxy Mode Suite 1.2.1.` See [release notes](RELEASE-v1.2.1.md) for verified behavior and remaining validation. The SK-D847N source upgrade worked; clean-device and comprehensive reboot/reconnect validation remain pending.

## Historical v1.1.2 APK installation (not v1.2.1)

For OpenWrt 25.12.5 mediatek/filogic with official sing-box and LuCI already installed, download the two exact packages and manifest from the [v1.1.2 release](https://github.com/GodBlessAmerica/openwrt-proxy-mode-suite/releases/tag/v1.1.2). Use a trusted LAN SSH session; back up private profiles first. Do not mix source-managed and APK-managed files without checking ownership.

```sh
(
set -e
D=$(mktemp -d /tmp/proxy-apk.XXXXXX)
cd "$D"
BASE=https://github.com/GodBlessAmerica/openwrt-proxy-mode-suite/releases/download/v1.1.2
for f in proxy-mode-core-1.1.2-r1.apk luci-app-proxy-mode-1.1.2-r1.apk SHA256SUMS; do
  wget -4 -T 60 -O "$f" "$BASE/$f"
done
sha256sum -c SHA256SUMS
apk add --allow-untrusted ./proxy-mode-core-1.1.2-r1.apk ./luci-app-proxy-mode-1.1.2-r1.apk
proxy-mode status
)
```

The APKs are not signed by an official OpenWrt repository key. Check the manifest before installing. Full clean-install and reboot regression remain pending.

## Automatic DNS bootstrap (introduced in v1.1.1)

For eligible single-hop or A-B VLESS configurations with an IPv4-resolvable first-hop hostname, one proxied HTTPS DNS server and no custom resolver/rules, the suite adds direct AliDNS HTTPS bootstrap (223.5.5.5, TLS dns.alidns.com), sets the first-hop and default domain resolvers, and keeps ordinary DNS on the existing proxied DoH. A-B detour is preserved. New/edited profiles and legacy modes prepared during switching/start/restart/recovery are normalized. A singleton IPv4 /32 TUN exclusion is treated as legacy and removed on eligible profiles; multiple exclusions are preserved. Literal addresses and custom resolvers are not automatically rewritten. AAAA-only first-hop hostnames are not supported by this normalization. Bootstrap and other default-resolver lookups can leave directly; this is not a zero-leak guarantee. Configuration validation and offline regression are not substitutes for device testing.

## IPv6 uplink control-plane maintenance (v1.1.2)

The device operator reproduced an IPv6 acquisition failure while an IPv4 TUN proxy was running: router solicitation and DHCPv6 requests were rejected by sing-box. Stopping the proxy temporarily restored IPv6 acquisition. The v1.1.2 preview is currently working according to the operator.

The wrapper and three-second watchdog reconcile tagged nftables exceptions for neighbor discovery and link-local DHCPv6 on configured DHCPv6 interfaces that match an IPv4 default-route device, excluding LAN. These exceptions do not intentionally permit ordinary public IPv6 traffic or change forwarding. Before switching to a literal IPv6 node, the wrapper retries route readiness for up to 30 one-second iterations without stopping the current proxy. The existing independent IPv6 upstream guard remains in place. An explicit block policy still prevents switching to IPv6 upstream.

A configured DHCPv6 interface and IPv6-capable upstream are prerequisites. No automatic network UCI provisioning is performed. Reboot, reconnect, address renewal and leakage regression are not yet fully verified; these remain known verification limits.

### Optional wireless uplink IPv6 setup

Only for a router already using the logical interface `wwan` and an IPv6-capable upstream. If a working DHCPv6 interface already exists, leave it unchanged. For wired WAN use the existing wan6 configuration instead. Use trusted LAN SSH; network reload may briefly disrupt connectivity. Back up the network configuration first.

```sh
(
set -e
umask 077
uci -q get network.wwan >/dev/null
if uci -q get network.wwan6 >/dev/null; then
  echo 'wwan6 already exists; inspect rather than overwrite'
  exit 1
fi
cp -p /etc/config/network "/root/network-before-wwan6-$(date +%Y%m%d-%H%M%S)"
uci set network.wwan6=interface
uci set network.wwan6.proto=dhcpv6
uci set network.wwan6.device=@wwan
uci set network.wwan6.reqaddress=try
uci set network.wwan6.reqprefix=no
uci set network.wwan6.peerdns=0
uci set network.wwan6.delegate=0
uci set network.wwan6.defaultroute=1
uci set network.wwan6.auto=1
uci commit network
/etc/init.d/network reload
ifup wwan6
)
```

Ensure the DHCPv6 interface is assigned to the intended upstream firewall zone using LuCI if needed; do not weaken forwarding policy. Check `ifstatus wwan6`, `ip -6 route show table all`, and `nft list chain inet sing-box output_udp_icmp` for tagged bootstrap exceptions. Keep diagnostic addresses and logs private. A missing upstream route is not a JSON validation failure.

## Optional: change the LAN subnet

Proxy Mode does not require a specific LAN address. Change it only if you want a different local subnet or need to avoid a conflict with the upstream network.

Example: change the LAN address to `10.88.0.1/24`:

```sh
uci set network.lan.ipaddr='10.88.0.1'
uci set network.lan.netmask='255.255.255.0'
uci commit network
/etc/init.d/network restart
```

The current SSH/LuCI session will normally disconnect after the network restart. Reconnect using the new address, for example:

```sh
ssh root@10.88.0.1
```

Choose a LAN subnet that does not overlap the upstream network. For example, if the uplink is `192.168.71.0/24`, `10.88.0.0/24` is a non-overlapping example.

You can also change the LAN address from LuCI under **Network → Interfaces → LAN**.

## Historical rc3 installation: GitHub Release APKs

For rc3, install:

```text
proxy-mode-core-1.0.0-r13.apk
luci-app-proxy-mode-1.0.0-r7.apk
SHA256SUMS
```

### Direct download on the router

```sh
cd /tmp
wget -4 -T 60 -O proxy-mode-core-1.0.0-r13.apk \
  https://github.com/GodBlessAmerica/openwrt-proxy-mode-suite/releases/download/v1.0.0-rc3/proxy-mode-core-1.0.0-r13.apk
wget -4 -T 60 -O luci-app-proxy-mode-1.0.0-r7.apk \
  https://github.com/GodBlessAmerica/openwrt-proxy-mode-suite/releases/download/v1.0.0-rc3/luci-app-proxy-mode-1.0.0-r7.apk
wget -4 -T 60 -O SHA256SUMS \
  https://github.com/GodBlessAmerica/openwrt-proxy-mode-suite/releases/download/v1.0.0-rc3/SHA256SUMS
sha256sum -c SHA256SUMS
```

`-4` forces IPv4 and `-T 60` allows extra time for GitHub and its Release CDN on router connections. If the first HTTPS attempt times out, retry the same command.

Expected verification:

```text
luci-app-proxy-mode-1.0.0-r7.apk: OK
proxy-mode-core-1.0.0-r13.apk: OK
```

Install:

```sh
apk add --allow-untrusted /tmp/proxy-mode-core-1.0.0-r13.apk
apk add --allow-untrusted /tmp/luci-app-proxy-mode-1.0.0-r7.apk
```

The Release APKs are not signed by an OpenWrt repository key, so `--allow-untrusted` is expected here. Only use it after downloading from this project's Release page and verifying `SHA256SUMS`.

### Copy from another computer

If the router cannot download directly from GitHub Release, download the same three files on another computer and copy them to `/tmp`:

```sh
scp proxy-mode-core-*.apk root@ROUTER_IP:/tmp/
scp luci-app-proxy-mode-*.apk root@ROUTER_IP:/tmp/
scp SHA256SUMS root@ROUTER_IP:/tmp/
```

Then on the router:

```sh
cd /tmp
sha256sum -c SHA256SUMS
apk add --allow-untrusted /tmp/proxy-mode-core-*.apk
apk add --allow-untrusted /tmp/luci-app-proxy-mode-*.apk
```

## Fresh-router behavior

The official sing-box package may create `/etc/sing-box/config.json`; Proxy Mode does not treat that file as a managed mode.

On a fresh router with no valid `/etc/sing-box/modeN.json`:

- Proxy Mode remains unconfigured;
- `sing-box.main.enabled` remains `0`;
- no managed mode is invented;
- unconditional sing-box `rc.d` autostart is disabled;
- the official `/etc/init.d/sing-box` implementation remains intact.

Typical fresh status:

```text
当前模式：未配置
配置文件：未设置
运行状态：已停止
```

## Add the first mode in LuCI

Open:

**LuCI → Services → Proxy Mode**

Then:

1. Click **Add Mode**.
2. Enter a Mode Number from `1` to `999`, for example `6`.
3. Choose **Custom JSON**.
4. Enter a name, for example `Mode 6`.
5. Paste a complete known-good sing-box JSON configuration.
6. Click **Create**.

The backend validates it with `sing-box check` before creating the mode. A Mode Number of `6` creates:

```text
/etc/sing-box/mode6.json
```

Validate manually if desired:

```sh
sing-box check -c /etc/sing-box/mode6.json
```

Then switch/start it:

```sh
proxy-mode 6
```

The first activation automatically changes `sing-box.main.enabled` to `1`.

## Upstream interface pinning is optional

Basic proxy operation and manual mode switching do not require `sing-box.main.ifaces` when a usable IPv4 default route already exists.

For a router with a known WAN/WWAN interface, setting it is recommended because recovery after boot or reconnect can then wait for the intended interface rather than any default route.

Example for a Wi-Fi STA uplink named `wwan`:

```sh
uci set sing-box.main.ifaces='wwan'
uci commit sing-box
```

With this setting, recovery waits for `wwan` plus an IPv4 default route. Without it, the wrapper falls back to default-route readiness.

## Existing-router reinstall behavior

The suite preserves production mode files. Selection order is:

1. valid managed configuration used by a running sing-box process;
2. otherwise a valid saved managed `sing-box.main.conffile`;
3. otherwise a valid `/etc/sing-box/mode1.json` fallback when present;
4. otherwise remain unconfigured.

Back up important routers before upgrades:

```text
/etc/config/sing-box
/etc/config/proxy-mode
/etc/sing-box/
```

## Source installation from GitHub

For development/recovery only using the moving `main`; use the fixed installer above for everyday installation:

```sh
cd /tmp
rm -rf openwrt-proxy-mode-suite openwrt-proxy-mode-suite-main proxy-mode-suite.tar.gz
wget -4 -T 60 -O proxy-mode-suite.tar.gz \
  https://github.com/GodBlessAmerica/openwrt-proxy-mode-suite/archive/refs/heads/main.tar.gz

tar -xzf proxy-mode-suite.tar.gz
mv openwrt-proxy-mode-suite-main openwrt-proxy-mode-suite
cd openwrt-proxy-mode-suite
sh scripts/test-dns-bootstrap.sh
sh scripts/install.sh
```

Expected fresh-install output includes:

```text
Proxy Mode owns sing-box boot sequencing; unconditional sing-box autostart is disabled.
Fresh install: no managed mode found; Proxy Mode remains unconfigured.
```

v1.2.1 is a source release; no v1.2.1 APK artifacts are provided here. Do not use older APKs as an upgrade to v1.2.1. Historical rc3 instructions are for recovery only.

## Verify after installation

```sh
proxy-mode status
proxy-mode health
uci -q show sing-box
pidof sing-box
ls -l /etc/rc.d/*sing-box* 2>/dev/null || echo "sing-box rc.d autostart disabled"
```

On a fresh unconfigured router, there should be no sing-box process and no `Sxxsing-box` rc.d link.

If LuCI looks stale after upgrading:

```sh
rm -f /tmp/luci-indexcache
rm -rf /tmp/luci-modulecache/* 2>/dev/null || true
/etc/init.d/rpcd restart
/etc/init.d/uhttpd restart
```

Then hard-refresh or use a private/incognito browser window.

## Boot and WWAN recovery

Proxy Mode deliberately disables unconditional sing-box `rc.d` startup. The selected mode is started by Proxy Mode only after upstream readiness is confirmed.

When a configured interface such as `wwan` emits `ifup`, `/etc/hotplug.d/iface/99-proxy-mode` schedules recovery. Recovery is serialized with a lock so duplicate interface events do not create concurrent restart races. The wrapper waits for interface readiness and an IPv4 default route before restarting the selected mode.

Useful checks:

```sh
ubus call network.interface.wwan status
ip -4 route
proxy-mode status
pidof sing-box
cat /tmp/proxy-mode-recover.log 2>/dev/null
logread | grep -Ei 'proxy-mode|sing-box|wwan' | tail -100
```

On the RAX3000M reference setup, multiple enabled 5 GHz STA profiles assigned to the same `wwan` caused availability problems. Keep only the intended uplink enabled unless failover has been explicitly tested.

## Safe switching

For numeric mode switches, the wrapper:

1. waits for the configured upstream/default route;
2. synchronizes a simple host `route_exclude_address` when applicable;
3. enables sing-box if this is the first managed-mode activation;
4. starts the candidate mode;
5. tests local DNS;
6. restores the previous configuration if the health check fails.

## Build locally

```sh
sh scripts/prepare-sdk.sh /path/to/sdk
cd /path/to/sdk
make package/proxy-mode-suite/proxy-mode-core/compile V=s -j1
make package/proxy-mode-suite/luci-app-proxy-mode/compile V=s -j1
```

See [`USAGE.md`](USAGE.md) and [`PACKAGING.md`](PACKAGING.md).
