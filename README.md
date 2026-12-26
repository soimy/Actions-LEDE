# Actions-LEDE

基于 [coolsnowwolf/lede](https://github.com/coolsnowwolf/lede) 的多平台定制固件仓库，使用 GitHub Actions 编译并发布 LEDE 固件。

x86/64 提供 BIOS 与 UEFI 两种镜像。[隔离测试与回滚说明](vm/isolated/README.md) 记录了镜像选择、同版补包、验证方法及限制。

## 精简策略

本仓库的目标不是制作“所有软件都预装”的大而全固件，而是提供一个开机即可使用、体积适中、便于维护的基础系统：

- 只把网络接入、DNS、代理、基础管理、存储和救援所需的软件编译进固件。
- 大体积、低频使用、硬件相关或可以独立升级的软件，改为通过 iStore 按需安装。
- 不因为某个软件“可能会用到”就默认编译，减少启动服务、依赖冲突和升级负担。
- 每个平台保留必要的硬件配置；应用层的软件取舍尽量保持一致。

因此，刷机后的固件是“最常用功能 + iStore 扩展”的组合，而不是完整软件集合。首次启动后可以在 LuCI 的 iStore 页面安装下面列出的可选应用。

## 默认内置的软件

| 分组 | 内置内容 | 说明 |
| --- | --- | --- |
| 应用商店 | `luci-app-store`、`taskd`、`luci-lib-taskd`、`luci-lib-xterm` | iStore 核心内置，方便首次启动后继续扩展 |
| DNS | 系统 `dnsmasq`、`luci-app-smartdns` | dnsmasq 负责基础 DHCP/DNS，SmartDNS 提供增强解析 |
| 代理 | `luci-app-passwall` | 代理组只保留 PassWall；当前启用 NaiveProxy、Sing-box、Xray、Hysteria |
| VPN | `luci-app-zerotier` | x86 另带 Tailscale，两个服务默认均不入网 |
| 存储 | exFAT、Samba4、NFS | 包括 `kmod-fs-exfat`、`exfat-fsck`、`exfat-mkfs`、`luci-app-samba4`、`luci-app-nfs`；不启用 RAID |
| 专用功能 | Lucky、UPnP | 保留 `luci-app-lucky` 和 `luci-app-upnp`；Lucky 服务文件由构建脚本补齐 |
| 常用管理 | Argon、ttyd、文件传输、DDNS、访问控制、自动重启、WOL 等 | 具体内容随平台配置略有不同 |

PassWall 只保留这一套代理管理界面；OpenClash、SSR-Plus 不编译。PassWall 配置中未启用的其他后端也保持关闭，后续需要时再单独加入。

部分平台还会保留自身必要的功能，例如 R1 Plus/LTS 的 Docker、Rockchip 的 CPU 频率管理、Filogic 的同步拨号，不代表所有平台都会安装这些软件。

## 推荐通过 iStore 安装的软件

以下软件仍然保留使用需求，但不放进每个固件的默认镜像。这样可以减少镜像体积，也避免不需要的常驻服务。

| 功能 | 推荐的 iStore 软件 | 选择理由 |
| --- | --- | --- |
| 云盘 | Alist、阿里云盘 WebDAV | 体积和运行时依赖较大，按需安装；云盘需求没有删除 |
| 流量统计 | `luci-app-nlbwmon` | 统计功能只保留一个，选择轻量的 nlbwmon |
| VPN | Tailscale | 仅其他平台按需选装，x86 使用随固件编译的版本 |
| 消息推送 | `luci-app-pushbot`（全能推送） | 使用场景因人而异，适合按需安装 |
| KMS | `luci-app-vlmcsd` | 低频使用，不作为基础服务启动 |
| 网络工具 | `luci-app-udpxy` | 特定组播/代理场景使用，不并入 PassWall 基础栈 |
| 磁盘管理 | `luci-app-diskman`、`luci-app-hd-idle` | 与具体磁盘和硬件场景相关 |

`luci-app-aliyundrive-fuse` 已明确移除，不再作为默认方案；阿里云盘 WebDAV 通过 iStore 保留。安装时进入 LuCI → iStore 搜索对应软件即可，具体包名以当前 iStore 索引为准。

## 明确不包含的功能

- **FRP**：客户端和服务端都不保留。
- **5G 软件栈**：不加入 5G modem、拨号和相关管理软件。
- **x86 可选 Wi-Fi 驱动**：虚拟机/x86 配置不加入无线驱动族；真实路由器 target 的平台基础无线支持由上游 target 自己决定。
- **RAID**：不编译 RAID 管理和相关扩展。
- **KSMBD**：当前内核兼容性不足，统一使用 Samba4。
- **vsftpd/vsftpd-alt**：存在文件冲突，当前两者都不选。
- **多套统计和代理管理界面**：只保留 nlbwmon 与 PassWall，其他方案按需处理。
- **阿里云盘 FUSE**：`luci-app-aliyundrive-fuse` 删除；保留阿里云盘 WebDAV 的 iStore 安装路径。

`configs/filogic.txt` 中的 `fzs_5gcpe-p3` 只是上游硬件 target profile 名称，不代表启用了 5G 软件包。若连这个硬件 profile 也要从固件目标列表删除，需要另外修改 target 配置。

## 支持的平台与配置

| 工作流 | 平台/配置 | 触发方式 |
| --- | --- | --- |
| [`build-x86.yml`](.github/workflows/build-x86.yml) | x86/64，`configs/packages-x86.txt` | 手动、`repository_dispatch`、定时 |
| [`build-rockchip.yml`](.github/workflows/build-rockchip.yml) | Rockchip ARMv8，`configs/rockchip-L.txt` + `configs/packages.txt` | 手动 |
| [`build-r1_plus_LTS.yml`](.github/workflows/build-r1_plus_LTS.yml) | Orange Pi R1 Plus/LTS + Docker，`configs/r1pluslts-with-docker.txt` | 手动 |
| [`build-mtkfilogic.yml`](.github/workflows/build-mtkfilogic.yml) | MediaTek Filogic，`configs/filogic.txt` + `configs/packages-L.txt` | 手动 |
| [`build-allwinner.yml`](.github/workflows/build-allwinner.yml) | Allwinner Cortex-A53，`configs/allwinner.txt` + `configs/packages-L.txt` | 手动 |

构建环境为 Ubuntu 24.04。x86 使用 [LEDE 固定提交](configs/x86.revision) 与 [feeds 锁定清单](configs/x86.feeds)，其他平台沿用各自的工作流。

## 发布节奏

- x86 手动和 `repository_dispatch` 仅保留 Actions artifact。只有本仓库 main 定时任务可发布新版本，每月 1 日 20:00 UTC 运行。x86 不自动覆盖或清理 Release。
- Rockchip、R1 Plus/LTS、MediaTek Filogic、Allwinner 仍使用各自的手动发布流程。其他工作流可能清理旧资源，请独立归档获准使用的版本。

发布页面：[GitHub Releases](https://github.com/soimy/Actions-LEDE/releases)；构建状态：[GitHub Actions](https://github.com/soimy/Actions-LEDE/actions)。

## 构建流程

x86 在空构建目录运行 [prepare.sh](scripts/x86/prepare.sh)，编译完成后由 [collect.sh](scripts/x86/collect.sh) 检查内核、签名索引、关键包和镜像。其余平台的通用步骤如下。

1. 克隆 LEDE 源码。
2. [`scripts/feeds-extra.sh`](scripts/feeds-extra.sh) 加入 `smpackage` 和 `istore` feed。
3. 执行 `./scripts/feeds update -a`。
4. [`scripts/packages.sh`](scripts/packages.sh) 清理重复包、修复冲突、重建 feed 索引，并补齐 Lucky 服务文件。
5. 执行 `./scripts/feeds install -a`，追加平台配置和软件包配置。
6. 运行 [`scripts/init-settings.sh`](scripts/init-settings.sh)，分阶段编译工具链、内核、插件和固件。

删除 feed 目录后必须执行 `./scripts/feeds update -i`，否则旧索引可能导致代理依赖包找不到或安装到错误来源。

## x86 虚拟机

默认 LAN 为 `192.168.0.1`。首次启动请断开外部网络，通过虚拟机控制台执行 `passwd`，核实 WAN/LAN 顺序。隔离验证使用 [独立实验网](vm/isolated/README.md)。原 [VM 工具](vm/README.md) 会创建真实上联，不适用于升级副本。

## 常用操作

```bash
# 手动触发 x86 构建
gh workflow run build-x86.yml --ref "$(git branch --show-current)"

# 查看最近运行
gh run list --workflow build-x86.yml --branch "$(git branch --show-current)" --limit 5

# 以 10 分钟间隔监控，并在失败时返回非零状态
gh run watch <run-id> --compact --interval 600 --exit-status
```

## 上游与配置入口

- 上游源码：[coolsnowwolf/lede](https://github.com/coolsnowwolf/lede)
- PassWall/代理 feed：[kenzok8/small-package](https://github.com/kenzok8/small-package)
- iStore feed：[linkease/istore](https://github.com/linkease/istore)
- 平台和软件包配置：[`configs/`](configs/)
- Feed 注入：[`scripts/feeds-extra.sh`](scripts/feeds-extra.sh)
- 冲突清理：[`scripts/packages.sh`](scripts/packages.sh)
- 本地 VM 验证：[`vm/README.md`](vm/README.md)
- 许可证：[`LICENSE`](LICENSE)
