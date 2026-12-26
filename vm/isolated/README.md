# x86 升级实验与恢复

当前 [GitHub 候选 e58b24a](#github-候选-e58b24a) 已通过合成验收，禁止据此直接切换生产。两个站点的真实副本、物理网卡、交换机、互联网和公网穿透均需另验。不要在宿主或生产路由器上运行这里的脚本，勿使用上级目录的联网脚本。

## 固件与补包

- 手动触发当前分支的 `build-x86.yml`，记录工作流 URL、提交、运行次数和 artifact 摘要。只有本仓库 main 定时任务能发布。手工复现时使用独立的 Ubuntu 24.04 环境，在空目录执行 [prepare.sh](../../scripts/x86/prepare.sh)，按 [工作流](../../.github/workflows/build-x86.yml) 的 make 顺序编译，最后执行 [collect.sh](../../scripts/x86/collect.sh)。不要在开发机执行 CI 清盘脚本。
- 校验下载来源和 artifact，再在同一目录执行 `sha256sum -c sha256sums`。按构建分别归档镜像、`lede.revision`、三个 buildinfo、manifest、`profiles.json`、`key-build.pub`、`packages.tar` 和校验清单。源码与 feeds 的输入分别在 [revision](../../configs/x86.revision)、[feeds](../../configs/x86.feeds)。构建时还应用仓库补丁。即使提交相同，不同构建也可能有不同的签名密钥和镜像摘要。
- 只用本次构建的私有离线镜像源。解包 `packages.tar` 后用 `usign -V -m packages/Packages -p key-build.pub` 验证索引。先比对设备内置公钥、内核版本与 kmod 的完整 kernel 依赖。将同版 packages 目录只读挂到实验机的 `/mnt/packages`，在临时 opkg 配置内保留签名验证，增加 `src/gz candidate file:///mnt/packages`。不要将官方或其他构建的 kmod 混入。需要未编译的模块时重新构建整套镜像和包。
- `distfeeds.conf` 为空，iStore 另装 `compatfeeds.conf`。离线验收时临时屏蔽该兼容源，核实签名检查明确通过且索引已载入。损坏签名的反例中，opkg 可能返回 0，同时报告 `Signature check failed` 并丢弃索引，不能只看退出码。
- BIOS 使用 `*-squashfs-combined.img.gz`，UEFI 使用 `*-squashfs-combined-efi.img.gz`。以当前客体的 `/sys/firmware/efi` 确定启动方式，记录总线、启动顺序和扇区数。启动分区 64 MiB，根分区 896 MiB。盘太小时仅离线扩展验证副本。磁盘尾部的未分配空间不计入 overlay。
- EFI 候选应解压为 **1,111,490,560 字节**（1060 MiB，2,170,880 个 512 字节逻辑扇区）。[UEFI 规范](https://uefi.org/specs/UEFI/2.10/05_GUID_Partition_Table_Format.html) 要求备份 GPT 头位于设备最后一个逻辑块，此处为 LBA 2,170,879。[检查脚本](../../scripts/x86/check_gpt.py) 在分离 fwtool 签名后核对解压流末尾、主备头、分区表 CRC 和 EFI 系统分区类型。
- 在隔离副本导入前核对原始镜像长度和分区表。导入后、升级并重启后都要重新确认客体实际系统盘、逻辑扇区大小和容量。对照 `/sys/class/block/<盘名>/queue/logical_block_size` 与 `/sys/class/block/<盘名>/size`（后者单位固定为 512 字节），关停副本后独立读回主备 GPT，不能靠管理界面四舍五入的容量。尺寸不匹配时只换新的实验盘或重做对应镜像，禁止缩减原盘或强制刷写。

## 独立恢复条件

1. 在两侧分别验证不经过待升级路由器或站间 VPN 的管理路径和控制台，确认恢复人员、可用存储和停机窗口。没有独立路径或复制会中断生产时，停在合成实验阶段。
2. 经批准后使用 PVE 受限备份存储，包含系统盘、EFI 变量盘、VM 配置和保密配置备份。记录备份标识与校验值。先恢复到独立 ID、独立磁盘并实测启动，保存未修改的原盘。快照不能替代独立备份。不要在公开仓库、CI 或测试日志写入身份、账号和真实配置。
3. 首启前核对宿主、源和目标 ID、磁盘所有权、启动模式、总线及资源。关闭自动启动，移除继承的网卡、直通设备、共享存储、挂钩和外部路径。仅控制台启动，离线清除真实身份及网络配置，包括 PPPoE、DHCP、DDNS、VPN、代理、密钥和定时任务。完全净化后才接入无宿主地址、转发和上联的实验网，使用新 MAC、合成地址和临时身份。
4. 真实切换另约窗口。发生失联、错口、DNS 或转发异常立即停止切换。通过独立控制台撤回新增路由，关闭并隔离新实例后再恢复已验证的旧磁盘、EFI 和网络映射。避免双网关并存，逐项复测 WAN、DHCP、DNS、管理和跨站服务。保留旧 VPN 软件不代表旧控制器可信，回退前单独确认控制面和凭据安全。

## 合成测试

GitHub 验收使用独立网络命名空间和 TAP，本地历史实验在无外网的 rootless 容器中用内部回环 UDP 点对点连接 QEMU/KVM。无默认网关的 Linux 对端模拟 WAN、DNS、HTTP、SOCKS、PPPoE、隔离 Headscale 和 DERP，另用网络命名空间充当 LAN 客户端。

| DMI 产品名 | 启动与磁盘 | LAN 客户端 | 模拟 WAN |
| --- | --- | --- | --- |
| IsolatedLab-a | BIOS / SATA，468 MiB 副本扩至 2 GiB | a，10.61.10.100 | PPPoE，203.0.113.2 |
| IsolatedLab-b | OVMF / VirtIO SCSI，1060 MiB | b，10.62.20.100，两口 802.3ad | 静态，198.51.100.2 |
| IsolatedLab-peer | 独立 Linux 测试端 | 两侧网关均为本段 .1 | 198.51.100.1，测试 HTTP 为 198.18.1.1 |

1. 用空白写入层验证两种启动。检查只读基线摘要、分区和实际 overlay 余量。默认 LAN 为 `192.168.0.1`，各自物理隔离。控制台设置一次性密码，核实两个 VPN 都未入网。在 Linux 测试端对应命名空间用预装 Chromium 的 Playwright 执行 `python3 login.py <网关> <内核版本>`，仅从权限 0600 的 `/tmp/fixture.pass` 读取实验密码。验证登录表单、认证 cookie、状态页和内核渲染。重启后再测，并独立执行 SSH 公钥认证。
2. 从旧系统只读基线另建写入层，核对镜像 SHA-256 并执行 `sysupgrade -T`。拒绝强制刷写。仅恢复明确审核的文件。A 只保留合成 network，B 在旧客体中用 [migrate.sh](migrate.sh) 将旧 ifname 和 bonding 转为原生设备与桥，并从实际 tar 回读后再使用。新系统不恢复旧 LuCI 主题、fw3 脚本和旧包数据库。逐项核对双地址、链路聚合、接口、DHCP、DNS、代理和转发。实际静态路由、租约、映射和应用 ACL 要逐条迁移验证。
3. 两侧各执行 [forward.sh](forward.sh)。仅实验环境关闭 fullcone，允许两个测试端之间的双向流量，并在模拟 WAN 保留备用路由。核对 `fw4 check`、`nft list chain inet fw4 forward` 和转发计数器。用实际 SOCKS 日志验证 Passwall HTTP 与 DNS，检查策略路由顺序；单独测试 SmartDNS、UPnP 临时映射、重载和删除。
4. 仅在隔离控制端注册。先开启 UCI `tailscale.settings.enabled` 并启动服务。按 [站点互联](https://tailscale.com/docs/features/site-to-site)、[CLI](https://tailscale.com/docs/reference/tailscale-cli) 和 [Headscale 路由审批](https://headscale.net/stable/ref/routes/) 设置专用登录地址、`--accept-routes --accept-dns=false --snat-subnet-routes=false --netfilter-mode=off --advertise-exit-node=false --exit-node=`。只发布和审批各自客户端 /32。关闭自动防火墙管理后，必须由 fw4 限制精确方向和地址，禁止向真实控制端登记。`--accept-routes` 接受控制端允许的其他路由，实际接入前要审核全部可接收前缀和访问策略。
5. 两客户端分别启动 iperf3 服务，在 Linux 对端运行 [check.sh](check.sh)。同时检查表 52、默认路由、解析器摘要、tailscale0 计数器和对端实际收到的源地址。依次验证备用路径、直连、受控丢弃点对点 UDP 后的 DERP、恢复直连、重载与重启、撤回审批后新连接回退。相同端点记录丢包、平均 RTT 和接收吞吐。隔离环境的数字不能用于估算公网性能。

## GitHub 候选 e58b24a

- 固件为 [e58b24a6dce2eb55a829d3c38e335280771fa8e0](https://github.com/soimy/Actions-LEDE/commit/e58b24a6dce2eb55a829d3c38e335280771fa8e0)。[手动构建](https://github.com/soimy/Actions-LEDE/actions/runs/51910414473) 成功，发布步骤跳过。[候选归档 17901885095](https://github.com/soimy/Actions-LEDE/actions/runs/51910414473/artifacts/17901885095) 共 529,250,872 字节，GitHub 标注 2027-03-26 06:39:15 UTC 到期。正式采用前需独立保存并复核完整归档。
- [独立验收](https://github.com/soimy/Actions-LEDE/actions/runs/51921122203) 使用 [验收分支中的脚本](https://github.com/soimy/Actions-LEDE/tree/8bfb1444d1121b22fc575eef9bdcad56ed03e6a2/scripts/lab)。仅在一次性 GitHub 执行器上通过无外网的 Linux 网络命名空间和 TAP 连接两台 KVM 虚拟机与模拟服务。没有使用任何生产身份、设备或数据。
- LEDE `bd19c6c57a42e104f1880ef613287c345b688db7` 和 8 个 feed 对应仓库锁定输入。OpenWrt 25.12.7（profiles 记录 `r0-bd19c6c5`），内核包 `6.18.71-1-4cf69593068bb2230deffc2d93710267`。Tailscale 1.106.6-1，ZeroTier 1.16.2-1，Passwall 26.12.13-r1，sing-box 1.14.11-1，Xray 26.12.22-1，Hysteria 2.14.1-1，SmartDNS 48.5-2，dnsmasq-full 2.93-1，miniupnpd-nftables 2.3.11-1，ppp-mod-pppoe 2.5.3-2，Argon 配置 3.2.3-r20261222，无 vlmcsd。
- 镜像签名和包索引验签通过，公钥指纹 `60e5f8b3d3a27ab0`。已核对 profiles 的两份镜像摘要、510 项安装清单及索引内 511 个 IPK 的 SHA-256。本版和对照版都显示 6.18.71，但内核 ABI 不同，严禁跨构建补包。

| 文件 | SHA-256 |
| --- | --- |
| GitHub ZIP | `0e65c410a309b1d986e5d67e455510c89861c6e4a18d494c3a77a7689a9bffd2` |
| BIOS `.img.gz` | `2ab85b7d919b4c4a2554820fd51515fef79f66381cdde82f2ea5b48bfc346dba` |
| UEFI `.img.gz` | `4de2b384bef569f39ac03f6d898bc164e8c32592772ad2020b8918c40f580362` |
| `packages.tar` | `1dc4095b2a4f20666c00cfedb9740de422ee436b9eb89f350761c7006fc4141d` |
| `packages/Packages` | `c1cb3ee2d0b8d5337ff38f085fed6d6e5c70777dd19a9c1b75fd13e904674b38` |
| `packages/Packages.gz` | `1a8fc5d1bac21580f1f8aaa5f7a37c78cf570f95efd8b438358c8ca6af24a1a2` |
| `packages/Packages.sig` | `d9e33f14558a25e6fcc610739e62709f2cc39774dcac37cbfc51e4a74d422c1f` |
| `key-build.pub` | `c7d71572662b7bd18db9f1b201ca7040819718c112c28aab822b3cd7da425b5f` |

### 实测及边界

- A 用官方 24.10.0 的 468 MiB SATA 实验盘另建写入层，仅扩展副本至 2 GiB。B 用官方 23.05.5 的 1060 MiB VirtIO SCSI 实验盘与独立 OVMF 变量。两套模拟旧系统均预置旧 Design 路径，配置形态见脚本，旧分区与真实设备并不相同。签名、类型、尺寸和两台 `sysupgrade -T` 都核对后才升级。预检提示缺少机型 metadata。只带 `etc/config/network`，没有强制参数，按整盘替换准备回退。
- BIOS 解压 1,007,157,248 字节。EFI 解压 1,111,490,560 字节，追加一个字节的反例被拒绝。B 升级前、升级后及重启后均为 2,170,880 个 512 字节扇区。关机读回全盘长度相同，主备 GPT、末尾 LBA 2,170,879 和 EOF 通过。两台旧盘及 EFI 变量摘要未变，另起写入层恢复原版本和旧网络字段。
- 两种启动各覆盖全新、全新重启、升级、升级重启。8 次 Chrome 登录均从 HTTP 403 登录表单完成实验账号认证，取得会话，HTTP 200 状态页渲染出内核。SSH 公钥认证通过，主题为 Argon。新系统首次设置密码前 root 锁定，两个 VPN 未启动。overlay 初始可用 666 MiB，装包和服务重启后 665 MiB。
- 升级后与重启后，两台均保留签名检查和上述公钥，distfeeds 为空，仅有 iStore 兼容源。测试时仅临时屏蔽该源，错误公钥导致索引被拒绝，恢复后 `opkg update` 验签和索引摘要通过。两端从本次归档的隔离 HTTP 源安装原先不存在的 iperf3 3.21-1，自动拉取 libiperf3 3.21-1，同时安装 kmod-dummy 6.18.71-1，均无强制选项。dummy 加载和重启后再次加载成功。dummy、bonding、tun、wireguard、mlx5-core 和 ixgbe 依赖的完整内核包 ID 都匹配。
- PPPoE 模拟拨号和静态 WAN、双侧 DHCP、DNS、HTTP、B 侧桥的第二地址、两端聚合成员 2 → 1 → 2 和降级期间 HTTP 均通过。双侧 Samba 只读共享成功，UPnP 映射在重载前后可传输，删除后连接失败。A 的 SmartDNS 1053 独立解析成功。Passwall 分别用 sing-box、Xray，实验代理日志和独立 DNS 查询证实重启前后两端流量经过代理。
- 两次 DNS 就绪探测分别持续 15 和 12 秒，本轮未漏答。这是连续探测时间。早期对照版在网络重载后曾有短时拒绝，不能承诺无中断。fw4 转发链先进入实验隧道分区，再到 UPnP 和最终拒绝。Passwall 的 fwmark 规则优先级 999、表 999，Tailscale 优先级 5270、表 52。
- 隔离 Headscale v0.29.9 仅批准两个客户端 /32。默认路由和上游解析器清单不变，相邻非测试地址仍走模拟 WAN。重启后两侧隧道接收规则各从 0 增至 3，备用规则为 0。撤回后新连接使备用规则各增至 3，隧道计数保持 3。每组的 iperf3 服务端均看到真实的合成 LAN 源地址。
- 两端点每向 ping 10 次，单流 TCP 接收测 3 秒，以下均为同一执行器上的短样本，各轮 0% 丢包。每格依次为 A 到 B、B 到 A，不能外推到真实互联网。

| 合成路径 | 平均 RTT (ms) | TCP 接收 (Mbit/s) |
| --- | --- | --- |
| 模拟 WAN，审批前 | 1.171 / 0.977 | 611.9 / 584.6 |
| 直连 | 1.917 / 1.708 | 318.7 / 474.5 |
| 直连，Passwall 与 fw4 重载后 | 1.674 / 1.647 | 313.6 / 469.6 |
| 实验 DERP | 1.877 / 2.171 | 139.0 / 134.4 |
| 重启后直连 | 1.903 / 1.620 | 324.1 / 456.2 |
| 撤回审批后模拟 WAN | 1.123 / 1.045 | 630.7 / 582.0 |

实际升级前仍需在独立管理条件下完成双侧真实备份恢复、隔离副本迁移、直通网卡与交换机、现有转发和代理策略核验，另行安排真实公网测量。旧版的额外代理 ACL、静态路由、端口映射及二级地址需逐项确认。已安装的 WireGuard 模块只验了依赖。未验证生产 VPN、外部 DNS、真实拨号与公网穿透，未发布正式版本。

## 历史对照 8a3bc3a

[独立演练](https://github.com/soimy/Actions-LEDE/actions/runs/51916014141) 所用的 [历史 CI 构建](https://github.com/soimy/Actions-LEDE/actions/runs/51899627694) 和下列本地构建的 Argon 配置包版本不一致，且默认启用了不需要的 KMS 服务。该版仅用于对照。后续构建已排除重复包和默认 KMS 服务。

下列均为 [8a3bc3a](https://github.com/soimy/Actions-LEDE/commit/8a3bc3a6ed9113ccc8588e01affa61e95ac8d59e) 的隔离测试。前一版 `4b82573` 的本地构建因私有目录权限传入根文件系统而卡在 ubus，且 EFI 缺备份 GPT，不应部署。

### 本地构建

- Ubuntu 24.04 rootless 容器，LEDE `bd19c6c57a42e104f1880ef613287c345b688db7`，8 个 feed 与锁定清单一致。OpenWrt 25.12.7，内核包 `6.18.71-1-2e0d7b82d592fd28bf860a770b7cc0f4`。Tailscale 1.106.6、ZeroTier 1.16.2、Passwall 26.12.13、sing-box 1.14.11、Xray 26.12.22、SmartDNS 48.5。
- BIOS 和 UEFI 的 fwtool 签名均用本次公钥验证。x86 generic 未声明支持设备列表，旧系统 `sysupgrade -T` 提示无机型 metadata，并提示分区变化将整盘重写。镜像签名和启动类型、磁盘容量需分别核验，不能凭退出码认定兼容。
- A 从 OpenWrt 24.10.0 的独立写入层扩盘，B 从 23.05.5 的独立写入层迁移。两侧均通过预检后只带 network 升级，无强制参数。B 侧离线读回完整磁盘，主、备 GPT 校验通过。旧盘与 OVMF 变量基线校验不变，另建写入层验证旧系统恢复。
- 全新启动、全新重启、升级、升级后重启共八次 Chromium 登录和状态页读取均成功，SSH 公钥认证通过，主题为 Argon。开机可用 overlay 666 MiB，实验服务运行后约 665 MiB。默认两个 VPN 进程均未运行。
- PPPoE、静态 WAN、客户端 DHCP/DNS、HTTP 和 Samba 合成只读共享通过。模拟网卡须提供速率与双工信息，虚拟 PPPoE 服务需超时回收掉线会话。实测 802.3ad 两端均为双成员，单链路断开和恢复后 HTTP 均可用。独立测试 SmartDNS 1053，Passwall 的 Xray 与 sing-box 后端均在 SOCKS 端留下了模拟 HTTP 和 DNS 请求。UPnP 端口映射在重载前后均可传输，删除后连接失败。
- 保留 iptables legacy 二进制，实际转发由 fw4/nftables 处理，测试时无 legacy 追加规则。Passwall 的标记规则优先级 999，表 999，Tailscale 查询表 52 的优先级 5270。实验分区的转发跳转位于 UPnP 和最终拒绝之前。
- 签名公钥指纹 `25a693f17280af32`。513 项已安装，签名索引 511 项，kernel 与 libc 另外随包归档。两侧升级和重启后有效源、签名开关及指纹一致。临时仅信任错误公钥时拒绝索引，恢复后验签和索引摘要匹配。独立临时层卸载 WOL 翻译、应用和 etherwake，确认三者均不存在后仅请求安装翻译，同一离线源自动供应两个依赖，重启后仍可用。没有未预装的可选 kmod，核对了五个关键模块的完整 kernel 依赖，未卸载或试装模块。

| 本地文件 | SHA-256 |
| --- | --- |
| BIOS .img.gz | `b078be8c7756cd7d12f4dcdda602f269566e54dbb95bd21f6781b4339c4307af` |
| UEFI .img.gz | `b7ef56f6dd3255799eea2da956a9132bafb3af466c7935f0f2ba2772fcc1409e` |
| packages.tar | `3f785584d6b6d901779adf2c35f87f2fcc2c9b011729102816ccbe7a2dda0d3d` |
| Packages | `b75af91f025f79eb540c8de51ae2dcb055cf2ccef2733d72958fa220536760d9` |
| Packages.gz | `6b0e313bbd691d7442817b9e1683d906696de2fe5199c19486240158102f8a92` |

同一对合成 LAN 端点每向 ping 10 次、iperf3 单流 3 秒。表中每格依次为 A 到 B、B 到 A。各轮无丢包，接收端看到原始源地址。样本短、同宿主且含软件模拟 PPPoE，首轮备用路径的反向吞吐尤其不稳定。

| 本地实验路径 | 平均 RTT (ms) | TCP 接收 (Mbit/s) |
| --- | --- | --- |
| 审批前模拟 WAN | 0.77 / 0.86 | 149.5 / 9.7 |
| 仅审批两条 /32，直连 | 1.49 / 1.08 | 130.1 / 86.6 |
| Xray 启用后直连 | 1.25 / 1.15 | 123.2 / 89.9 |
| 本地 DERP | 1.41 / 1.34 | 81.4 / 76.9 |
| 恢复直连，sing-box 和 Xray，重载 fw4 | 1.08 / 1.06 | 121.8 / 81.5 |
| 两侧重启后直连 | 1.30 / 1.05 | 117.4 / 81.9 |
| 撤回审批，新连接重走模拟 WAN | 0.74 / 0.73 | 154.3 / 127.4 |

通过源地址选路、接收端连接日志和 fw4 规则计数交叉确认。重启后测试流量命中隧道，备用规则计数为零。撤回后备用计数增加，隧道接收计数不变。相邻非测试地址始终走模拟 WAN，默认路由和上游解析器清单未变化。最后清空实验路由并关闭虚拟机。
