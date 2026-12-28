# Proxy Mode Suite v1.2.1 — fixed source release

Release date: 2026-12-28

## 固定版本 / Source baseline

- Runtime source: [`e45c9bde59320b35889dc6079a8c58c3dfb2a5b8`](https://github.com/GodBlessAmerica/openwrt-proxy-mode-suite/commit/e45c9bde59320b35889dc6079a8c58c3dfb2a5b8).
- [Fixed source archive](https://github.com/GodBlessAmerica/openwrt-proxy-mode-suite/archive/e45c9bde59320b35889dc6079a8c58c3dfb2a5b8.tar.gz).
- Installation entry: [stable/v1.2.1 installer](https://raw.githubusercontent.com/GodBlessAmerica/openwrt-proxy-mode-suite/stable/v1.2.1/install.sh). It downloads the exact runtime commit, not main.
- `main` remains available for development; do not move the stable snapshot when adding future features.
- This is a source release, not a new firmware image or APK release.

## 安装 / Upgrade

Run from root over trusted LAN SSH (review the script and privately back up mode files and settings first):

```sh
curl -fL --retry 3 -o /tmp/proxy-mode-install.sh https://raw.githubusercontent.com/GodBlessAmerica/openwrt-proxy-mode-suite/stable/v1.2.1/install.sh && \
sh /tmp/proxy-mode-install.sh
```

Expected output: `Installed OpenWrt Proxy Mode Suite 1.2.1.`

LuCI: **Services → Proxy Mode**. Existing managed mode JSON and names are preserved; the installer selects a valid running or saved mode, with the documented fallback order; a fresh router with no managed mode remains unconfigured. Official sing-box binaries and service files are not replaced when already present. No firmware flash is required.

## Changes in v1.2.1

- Replace incompatible `pgrep` process checks with `pidof`.
- Repair process health detection and rollback state capture; check the watchdog's exact active config using NUL-delimited process arguments.
- Preserve existing IPv6 upstream guard and DNS bootstrap controls.
- Report process vs DNS/uplink health failure distinctly.
- Includes the v1.2.0 HTTPS native sing-box JSON subscription import, validated save and attempted activation/rollback; no automatic refresh or conversion from Clash/node-link lists.

## Validation and scope

- SK-D847N (OpenWrt 25.12.6, custom Linux 7.3.10): operator observed the original false-negative `pgrep`, two successful IPv6 VLESS mode switches after repair, successful source upgrade, working WWAN6 and proxied HTTPS from the router. On 2026-12-28 the operator confirmed the current main version working and requested a fixed release.
- RAX3000M (OpenWrt 25.12.5 reference): prior basic IPv6 operation and hostname-based A-B operation reported; full v1.2.1 device regression has not been independently verified.
- [Source regression CI](https://github.com/GodBlessAmerica/openwrt-proxy-mode-suite/actions/runs/52252273169) passed at the runtime commit (syntax, offline DNS bootstrap, subscription and rollback tests, including watchdog process identity).
- Full clean install, long-duration, UDP, sleep/reboot/reconnect/address renewal, LAN client egress and comprehensive leak testing on every configuration are not certified. The operator's confirmation is the release acceptance, not a guarantee for all devices/networks.
- A usable IPv4 default route is necessary for usual operation; literal IPv6 VLESS upstream needs a working WAN6/WWAN6 route, an IPv4-only TUN with auto_route/auto_redirect, and the independent guard. The suite does not provision the network interfaces automatically.
- Keep LAN access available. Confirm real client HTTPS/egress and do not treat process status or DNS alone as proof of successful forwarding. For multi-homed clients, isolate the intended uplink before testing; check for duplicate IPv6 addresses.

See [installation](INSTALL.md) and [usage](USAGE.md). Never publish private JSON, subscription URLs, access keys, logs or backups.
