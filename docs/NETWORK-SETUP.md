# 通用上游网络配置指南 / Universal WAN & WWAN setup

适用范围：OpenWrt 25.12（APK 系统）及兼容的 Proxy Mode Suite v1.2.1 源码版。参考流程适用于不同型号路由器和软路由；实际设备名、驱动、接口可用性及 IPv6 能力以本机为准。无需重刷固件。

本文的具体网络拓扑地址均为示意；不包含真实节点、订阅链接、设备 MAC、DUID、无线凭据、日志或用户配置备份。只在本机检查配置，不要把含有密钥或地址的输出公开。

## 1. 先选场景，不必把所有接口都建出来

| 场景 | IPv4 逻辑接口 | IPv6 逻辑接口 | Proxy Mode 上游列表 |
| --- | --- | --- | --- |
| 仅有线 DHCP 上网 | wan | wan6（按需） | wan |
| 仅无线中继（STA） | wwan | wwan6（按需） | wwan |
| 有线优先、无线备用 | wan + wwan | wan6 + wwan6（按需） | wan wwan |

上表是推荐的逻辑接口名，不是 Linux 物理设备名。不同设备可能有 eth0、eth1 或 DSA 命名网口；**不要因为其他设备使用某个网口，就把本机的 WAN 设备硬编码成那个名字**。已有 PPPoE、静态地址、VLAN、蜂窝或其他特殊上游时，保留原有配置，不套用本文的 DHCP 示例；Proxy Mode 的上游列表可填写实际使用的逻辑接口名，但 v1.2.1 的专门 IPv6 热插拔路径主要针对 wan6/wwan6。

### 先按 LuCI 确认基础连接

- 有线：在 **Network → Interfaces** 找到实际 WAN，连接上游路由器；只有上游提供 DHCP 时才选择 DHCP client。保留正确的物理设备/VLAN。
- 无线：在 **Network → Wireless** 扫描并加入目标 Wi-Fi，使用 STA（Client）模式，绑定逻辑接口 wwan（DHCP client），将其放入预期的上游防火墙区域。Wi-Fi 密码只在本机输入，不写入项目。不要把上游无线 STA 直接桥接进 LAN。
- 若设备只有单射频，STA 与 AP 同时工作能力、信道和速度取决于驱动及硬件。切换上游 Wi-Fi 可能导致本地 AP 暂时断开。
- LAN 与上游网段不能重叠；例如 LAN 使用 192.168.10.0/24，上游使用 192.168.20.0/24（仅为示例，不是要求）。已有可用 LAN 时不要为本文修改管理 IP。

## 2. 检查现状并备份

以下是常用只读检查项，不显示无线密码或 PPPoE 密码：

~~~sh
for i in wan wan6 wwan wwan6; do
    echo "===== $i ====="
    for key in proto device auto metric reqaddress reqprefix delegate; do
        value=$(uci -q get "network.$i.$key") || continue
        printf '%s=%s\n' "$key" "$value"
    done
done
uci -q get sing-box.main.ifaces
ip -4 route show default
ip -6 route show table all
ubus list 'network.interface.*'
~~~

现有 wan6/wwan6 已正常时无需重复创建。检查是否已有自动生成的动态 IPv6 接口（例如 wan_6），或其他 DHCPv6 客户端；不要在同一上游上盲目启动重复的 DHCPv6 接口。

在可信 LAN SSH 或串口下执行以下备份；网络 reload 可能中断 SSH。先保存或处理通过 LuCI/UCI 尚未提交的修改，不要把不相关的修改混入本次配置。备份含账号和网络设置，只保存在本机。

~~~sh
(
    set -e
    umask 077
    for pkg in network firewall sing-box; do
        [ -z "$(uci changes "$pkg")" ] || {
            echo "Uncommitted UCI changes in $pkg; review first"
            exit 1
        }
    done
    B="/root/proxy-network-backup-$(date +%Y%m%d-%H%M%S)"
    mkdir -m 700 "$B"
    cp -p /etc/config/network /etc/config/firewall "$B/"
    [ ! -f /etc/config/sing-box ] || cp -p /etc/config/sing-box "$B/"
    echo "Private backup: $B"
)
~~~

如备份命令失败，不继续配置。

## 3. 为现有 DHCP 上游增加 IPv6（按需）

OpenWrt 自行通过 SLAAC、DHCPv6 和路由通告获取 IPv6 地址与路由；Proxy Mode 不负责向上游申请地址。IPv6 地址由上游决定，不需要在 JSON 中写死本机公网地址。

下方命令仅为**已有 IPv4 DHCP 逻辑接口**补充缺失的 DHCPv6 接口。它不创建 IPv4 接口，不修改物理网口，不覆盖已有 IPv6 接口，也不自动 reload 网络。执行前确认上游支持 IPv6，且没有重复的动态 DHCPv6 客户端。

将 PARENTS 设为实际使用的场景：

- 仅有线：PARENTS='wan'
- 仅无线：PARENTS='wwan'
- 有线及无线：PARENTS='wan wwan'

~~~sh
(
    set -e
    PARENTS='wan wwan' # 按实际场景选择

    # 先检查所有目标，避免部分完成后才发现接口类型不符。
    for parent in $PARENTS; do
        case "$parent" in wan|wwan) ;; *) exit 1;; esac
        [ "$(uci -q get "network.$parent.proto")" = dhcp ] || {
            echo "$parent is missing or not DHCP; configure it manually first"
            exit 1
        }
    done

    for parent in $PARENTS; do
        child="$parent"6
        if uci -q get "network.$child" >/dev/null; then
            echo "$child exists; preserve and inspect"
            continue
        fi
        uci set "network.$child=interface"
        uci set "network.$child.proto=dhcpv6"
        uci set "network.$child.device=@$parent"
        uci set "network.$child.reqaddress=try"
        uci set "network.$child.reqprefix=no"
        uci set "network.$child.delegate=0"
        uci set "network.$child.defaultroute=1"
        uci set "network.$child.auto=1"
        echo "Prepared $child"
    done
    uci changes network
)
~~~

预期关系：wan6 → @wan；wwan6 → @wwan。若已有对应接口，保留配置、检查实际状态即可。

- reqaddress=try：尝试获得 DHCPv6 地址；上游也可能提供 SLAAC 地址。
- reqprefix=no、delegate=0：该例不向 LAN 请求或委派前缀，适合 IPv4-only TUN + IPv6 节点的场景。需要原生 LAN IPv6/前缀委派的网络不应盲目使用此设置。这也不是完整的 IPv6 防泄漏措施。
- defaultroute=1：允许接受有效的 IPv6 默认路由；实际是否获得路由取决于上游。
- 本例不修改 peerdns 或强制 DNS 服务器；保留符合本机策略的 DNS 配置。
- 仅看到 fe80::/10 链路本地地址或私有 ULA 不代表可以访问公网 IPv6 节点。

### 防火墙区域

在 **Network → Firewall** 中，确认上述 IPv4/IPv6 上游接口都属于预期的上游区域（常见名称是 wan）。新建的 wan6、wwan6 也要加入对应区域；不要把 LAN 加入 WAN，不要关闭防火墙或开放 WAN 管理，保留 DHCPv6 与必要 ICMPv6 的规则。

用于查询区域名称和成员（仅看本机）：

~~~sh
uci show firewall | grep -E '\.name=|\.network='
~~~

不同设备的区域位置与名称不一定相同，所以不要照抄 firewall.@zone[1] 等索引。自定义防火墙、独立 WAN 区域、VLAN 场景请保留原有安全策略。

### 提交与生效

在 LuCI 复核并保存应用，或在确认以上待提交内容和防火墙设置正确后，通过可信 LAN 或串口执行：

~~~sh
uci commit network
uci commit firewall
/etc/init.d/network reload
~~~

只对已配置且实际使用的接口执行 ifup wan6 或 ifup wwan6。网络恢复后检查 ifstatus；不要重复启动不存在的接口。若有线和无线并用，先分别测试每条线路是否能正常取址。

## 4. 可选：有线优先、无线备用

仅当两种 DHCP 上游及对应 IPv6 接口都已存在，并且确实希望有线优先时，选择这一策略示例。已正常运行的单上游或已有 mwan3/策略路由环境不必修改。

~~~sh
(
    set -e
    [ "$(uci -q get network.wan.proto)" = dhcp ]
    [ "$(uci -q get network.wwan.proto)" = dhcp ]
    uci set network.wan.metric='10'
    uci set network.wwan.metric='20'
    uci set network.wan.auto='1'
    uci set network.wwan.auto='1'
    for i in wan6 wwan6; do
        [ "$(uci -q get "network.$i.proto")" = dhcpv6 ] || continue
        [ "$i" = wan6 ] && metric=10 || metric=20
        uci set "network.$i.metric=$metric"
    done
    uci changes network
)
~~~

检查无误后执行 uci commit network 并在允许短暂断网的情况下 reload。不要覆盖已有策略路由设置。

通常 metric 较小的默认路由优先，但 IPv6 还受源地址策略、路由通告及实际链路状态影响；应检查实际路由，不能仅看 metric。此方案不是负载均衡或健康探测式故障转移。如果有线默认路由仍存在但公网已不可达，不保证自动切换无线；需要独立的链路健康检测或多 WAN 方案。拔线或重新关联时也可能存在恢复间隔。

## 5. 配置 Proxy Mode 上游列表

Proxy Mode 已安装且 sing-box.main 段存在时，可从以下三种方案中**只选择一条**：

~~~sh
# 仅有线:
uci set sing-box.main.ifaces='wan'
# 或仅无线:
# uci set sing-box.main.ifaces='wwan'
# 或双上游:
# uci set sing-box.main.ifaces='wan wwan'
uci commit sing-box
~~~

若不设置，上游检查会回退为 IPv4 默认路由检查。v1.2.1 在存在 IPv4 默认路由且列表中至少一个接口 up 时判定上游就绪。热插拔 ifup 事件会安排恢复已选择的 managed mode；wan6/wwan6 的 IPv6 专门恢复需要对应 IPv6 literal 节点等条件。该设计不是对每条线路持续探测，也不会自动在多个代理节点之间切换；路由由 OpenWrt 决定。

普通 IPv4 节点在仅提供 IPv4 的网络上可继续使用；纯 IPv6 地址的 VLESS 节点需要可用的公网 IPv6 路由。换到没有 IPv6 的网络时，手动选择可用的 IPv4 节点。无需每次更换上游 Wi-Fi 就改本机 IPv6 地址或节点 JSON；更换 Wi-Fi 时尽量沿用原 wwan 逻辑接口。

使用 v1.2.1 独立 IPv6 上游模式时，一般 block 策略必须为 allow；独立 guard 仅应允许所配置的 IPv6 TCP 上游和必要控制流量，并限制其他 IPv6 流量。状态中出现 general allow 与 independent guard active 并不矛盾。它不等于全双栈 LAN 代理，也不保证所有 IPv6 配置均无泄漏。

## 6. 实机验收（换网、重启、有线/无线切换后）

首先查看路由器状态：

~~~sh
for i in wan wan6 wwan wwan6; do
    echo "===== $i ====="
    ifstatus "$i" 2>/dev/null || true
done
ip -4 route show default
ip -6 rule show
ip -6 route show table all
proxy-mode status
pidof sing-box
nft list tables
fw4 check
~~~

随后分别确认：

- 上游实际分配的 IPv4、IPv6 地址及默认路由；未启用的接口 down 并不等于故障。
- 使用已知可用的 IPv4 节点和兼容的 IPv6 节点分别测试（若上游支持 IPv6）。
- 路由器自身 HTTPS 可用后，仍需从真实 LAN 客户端测试。可选用实际网络允许访问的 HTTPS 站点；以下为通用示例：

~~~sh
# 路由器 SSH 或 Linux/macOS 客户端:
curl -4 -I --connect-timeout 5 --max-time 15 https://example.com/
~~~

~~~powershell
# Windows PowerShell 客户端:
Get-NetRoute -DestinationPrefix "0.0.0.0/0"
curl.exe -4 -I --connect-timeout 5 --max-time 15 https://example.com/
~~~

同时验证实际出口 IP、DNS、所需 TCP/UDP 应用和防泄漏效果。手机测试时暂时关闭移动数据及手机本身的代理；电脑只保留连接被测路由器的网络适配器，避免双默认网关或其他通路干扰。若出现相同公网 IPv6 地址被两个设备使用，排查本机与上游的 DHCPv6 客户端标识、地址分配和重复地址；不要从其他设备复制 MAC 或 DUID。

如路由器能上网、LAN 客户端不通，先检查客户端默认网关、DNS、TUN 和防火墙转发。过程状态正常、DNS 成功或 guard 表存在本身都不是端到端成功的充分证明。不得为了测试而直接关闭防漏规则。

## 7. 恢复配置或进一步排查

如果代理模式选择异常但网络正常，用 SSH 选择已经验证可用的模式（以本机实际编号为准），或运行 proxy-mode recover（依赖上游就绪）。若出现 IPv6 节点失败，先查看 IPv6 路由，再检查节点和日志，不要盲目重刷固件或跨内核版本安装 kmod。

如需要撤销本文网络更改，优先使用 LuCI 的配置恢复或本地串口。已经提交的配置可以用第 2 节生成的同一份私有备份恢复。下方路径必须替换成实际备份目录；执行前确认备份确实属于本机且不覆盖后续需要保留的修改。确认当前可通过串口或 LAN 恢复，网络重载可能断开连接。

~~~sh
(
    set -e
    B='/root/REPLACE_WITH_YOUR_BACKUP_DIRECTORY'
    [ -f "$B/network" ] && [ -f "$B/firewall" ]
    # 仅在明确放弃本次未提交修改时才使用 revert。
    uci revert network 2>/dev/null || true
    uci revert firewall 2>/dev/null || true
    uci revert sing-box 2>/dev/null || true
    cp -p "$B/network" /etc/config/network
    cp -p "$B/firewall" /etc/config/firewall
    [ ! -f "$B/sing-box" ] || cp -p "$B/sing-box" /etc/config/sing-box
    /etc/init.d/network reload
    /etc/init.d/firewall reload
)
~~~

待上游恢复后再检查 proxy-mode status，必要时运行 proxy-mode recover。若不需长期保留备份，只在确认恢复路径与安全备份后妥善处理，不上传至 GitHub。

更多说明：[安装指南](INSTALL.md)、[使用指南](USAGE.md)、[v1.2.1 发布说明](RELEASE-v1.2.1.md)。
