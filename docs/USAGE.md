# Usage Guide

## Open the LuCI page

Open **LuCI → Services → Proxy Mode**.

The dashboard shows service state, current mode, active config path, IPv6 leak protection, firewall/DNS health, configured modes and recent logs.

If the page looks stale after an upgrade, hard-refresh or use a private/incognito window.

## Quick reference

```sh
proxy-mode status
proxy-mode health
proxy-mode recover
proxy-mode <number>
proxy-mode ipv6 block
proxy-mode ipv6 allow
proxy-mode start
proxy-mode restart
proxy-mode stop
```

## Fresh router

With no managed `modeN.json`, v1.2.1 reports:

```text
当前模式：未配置
配置文件：未设置
运行状态：已停止
```

The official default `/etc/sing-box/config.json` is not treated as a Proxy Mode configuration.

## Add a mode in LuCI

In **Mode Manager**:

1. Click **Add Mode**.
2. Enter an explicit **Mode Number** from 1 to 999.
3. Use **Custom JSON** for a new configuration, or clone an existing mode.
4. Enter a descriptive name.
5. Create the mode.

Example: Mode Number `6` creates `/etc/sing-box/mode6.json`.

The backend validates custom JSON with `sing-box check` before creating the file.

## Switch mode

```sh
proxy-mode 6
```

The wrapper waits for the configured upstream/default route, enables sing-box when activating the first real managed mode, starts the candidate, checks DNS and rolls back when appropriate.

## Restart current mode

```sh
proxy-mode restart
```

## WAN / WWAN network configuration

See [NETWORK-SETUP.md](NETWORK-SETUP.md) for a sanitized, reusable dual-stack configuration guide, including optional wired-first metrics, WAN6/WWAN6, checks and rollback. Proxy Mode does not automatically change network settings or select another proxy node when IPv6 is unavailable.

## WWAN recovery

Configure the upstream interface:

```sh
uci set sing-box.main.ifaces='wwan'
uci commit sing-box
```

Proxy Mode disables unconditional sing-box rc.d autostart. After boot, the selected mode is started only after the configured upstream is ready.

When `wwan` comes up, the hotplug hook schedules serialized recovery. Duplicate triggers are skipped while a recovery is already running.

Diagnostics:

```sh
ubus call network.interface.wwan status
ip -4 route
proxy-mode status
pidof sing-box
cat /tmp/proxy-mode-recover.log 2>/dev/null
logread | grep -Ei 'proxy-mode|sing-box|wwan' | tail -100
```

## IPv6 leak protection

Block IPv6:

```sh
proxy-mode ipv6 block
```

Allow it again:

```sh
proxy-mode ipv6 allow
```

When protection is active, Proxy Mode generates a `modeN-ipv6-block.json` variant and reports firewall, DNS-strategy and sing-box IPv6-rule health.

Edit the base `modeN.json`, not the generated protected variant.

For a literal IPv6 VLESS first hop with an IPv4-only TUN, the independent upstream guard is different from the general IPv6 block policy. Keep the general policy set to allow for that mode; the separate `proxy_mode_v6` nftables table permits the configured upstream IPv6 TCP endpoint and restricts forwarded IPv6. `proxy-mode status` can show "IPv6 upstream guard: active" alongside the general allow policy. Table presence and DNS health alone are not proof of a leak-free connection. Test from an actual LAN client with other uplinks and local proxies disconnected.

Validate manually:

```sh
sing-box check -c /etc/sing-box/mode6.json
```

## Mode files

```text
/etc/sing-box/mode1.json
/etc/sing-box/mode6.json
/etc/sing-box/mode6-ipv6-block.json
```

Names are stored in `/etc/config/proxy-mode`; the numeric ID controls the filename and switching command.

## Export/import

Export:

```sh
/usr/libexec/proxy-mode-export
```

Import:

```sh
/usr/libexec/proxy-mode-import /tmp/proxy-mode-backup-YYYYMMDD-HHMMSS.tar.gz
```

## Security

Do not publish real mode files or export archives. They may contain server addresses, UUIDs, passwords, private keys, short IDs, subscription URLs or other credentials.


## One-click subscription (introduced in v1.2.0; included in v1.2.1)

In LuCI **Services → Proxy Mode → Import Subscription**, enter an optional mode
name and a trusted HTTPS subscription URL, then select **Import & Switch**.
Use the provider's **complete native sing-box router JSON** format (one TUN with
`auto_route: true` and `auto_redirect: true`). Clash YAML, base64 node lists,
individual share links and mobile-only configs are not converted. For IPv6
literal first-hop VLESS profiles, the existing IPv6 upstream prerequisites
still apply. No automatic provisioning of WAN6/WWAN6 is performed.

The router downloads the profile itself using curl with certificate validation,
HTTPS-only redirects, a 25s transfer timeout and a 512 KiB size limit. It rejects
invalid profiles, adds the detected br-lan IPv4 CIDR(s) to TUN exclusions while
preserving existing exclusions, runs existing DNS normalization and `sing-box
check`, then allocates a free numeric mode without replacing existing files.
The profile is stored under /etc/sing-box with mode 0600; the name is registered
in UCI. The import runs as a background job so LuCI RPC does not wait for a
long switch. On activation failure the new validated profile is kept for manual
retry; the switch attempts to restore the prior selection and running/stopped
state, with an explicit warning if rollback fails. Success means service and
existing DNS health checks passed, not a verified egress IP or leak test.

The URL is not saved in UCI, mode JSON, browser storage or logs by the importer.
It is submitted to the authenticated router RPC and transiently visible to
local root; use only trusted LAN HTTPS and trusted providers. A complete
third-party config can specify arbitrary sing-box routing/listeners and remote
resources. Review provider trust and settings before activation. Download uses the
router's current connectivity. No periodic refresh or remote converter is used;
importing again creates a new mode. Existing modes and Wi-Fi settings are kept.
If the page is closed, reopen Mode Manager later to see saved modes. Use LAN SSH
as a recovery path; the LAN exclusion is not a guarantee against all profiles.

v1.2.0 also bypasses the mode-switch lock for read-only log queries and adds
signal cleanup for switch/watchdog locks. An already stale lock from an older
version may require manual cleanup only after verifying no switch is running.
Live-provider subscription tests and comprehensive cross-device regression remain pending.

