<div align="center">

<img src="design/brand/readme-banner.svg" width="100%" alt="AETHONE — 多协议隧道与代理客户端">

**面向 Android 的多协议隧道与代理客户端**

<p align="center">
  <a href="https://t.me/AETHONE"><img src="design/brand/telegram.svg" width="96" height="28" align="middle" alt="AETHONE on Telegram"></a>&nbsp;&nbsp;
  <a href="https://github.com/CHAKCAAD/AETHONE/releases/latest"><img src="design/brand/releases.svg" width="96" height="28" align="middle" alt="Latest AETHONE releases"></a>&nbsp;&nbsp;
  <a href="LICENSE"><img src="design/brand/license.svg" width="96" height="28" align="middle" alt="GNU AGPL-3.0 license"></a>
</p>

[🇬🇧 English](README.md) · [🇮🇷 فارسی](README.fa.md) · [🇷🇺 Русский](README.ru.md) · [🇨🇳 简体中文](README.zh-CN.md) · [🇹🇲 Türkmençe](README.tk.md)

</div>

---

## 项目简介

AETHONE 将多种网络技术和连接引擎整合到统一界面中，帮助用户更方便地管理隧道和代理连接，而不必分别操作底层组件。

Android 是主要支持平台。Windows 客户端也已提供，但目前仍处于**实验阶段**。

## 主要功能

- **多协议连接：** 集成 MASQUE、WireGuard（WARP）、GOOL、MIM、Tor、Psiphon 和 Lantern 等技术，并提供 Lantern over WARP、WARP over Lantern 等组合协议。
- **混合路由：** 组合不同连接路径，并选择使用第二路由的应用；支持基于域名和 IP 的规则。适用于 Android 和 Windows。
- **隧道与代理模式：** 使用 Android VPN 隧道或本地 SOCKS5 代理。在 Windows 上可选择隧道、代理或系统代理模式。
- **按应用路由：** 将指定应用纳入隧道，或将其排除。
- **智能 Auto：** 根据不同网络的历史表现为连接路线评分，将 Psiphon 纳入候选项，在需要时让 MASQUE 在 HTTP/2 与 HTTP/3 之间切换，并在短暂中断后尝试恢复。
- **Telegram 代理（Windows）：** 内置的本地 MTProto 代理，供 Telegram Desktop 使用，独立于 VPN 运行；点击「在 Telegram 中打开」即可一键完成设置。
- **流量分析：** 按应用和按网络统计用量，并提供每日图表和趋势。在 Android 上还可以按应用设置流量限制，并区分移动网络、Wi-Fi 和漫游。
- **SNI 工具：** 管理自定义 SNI 并执行连接扫描。针对 Psiphon 的 CDN 模式，还提供一键式 CDN 边缘节点扫描器。
- **连接详情：** 连接成功后显示当前连接的入口 IP、端口和 SNI。
- **快捷控制：** 通过主屏幕小组件、快捷设置磁贴和通知控制连接。
- **多语言界面：** 波斯语、英语、俄语、简体中文和土库曼语。

功能是否可用取决于平台和版本。实现情况与测试记录请参阅[功能矩阵](docs/FEATURE_MATRIX.md)。

## v1.0.7 新功能

- **Windows Telegram 代理：** 供 Telegram Desktop 使用的本地 MTProto 代理，与 VPN 分开运行。VPN 以系统代理或 TUN 模式连接时，它仍可继续工作；无法直接访问 Telegram 服务器时，会回退到经由 Cloudflare 的备用路线；并使用自己的 DNS 和 DNS over HTTPS 解析域名。默认监听端口 1443（可更改），可在 Windows 启动时随 AETHONE 一同启动，其流量用量会显示在「数据管理」中。
- **Windows 路由：** 新的按流路由引擎为 Windows 带来混合路由和按应用隧道，同时新增系统代理模式。
- **Windows 流量分析：** 按应用和按网络统计用量，提供每日图表和用量趋势。
- **Lantern over WARP 与 WARP over Lantern：** 适用于 Android 和 Windows 的两种新组合协议。
- **更智能的 Auto 模式：** 路线评分与恢复，Psiphon 成为 Auto 候选项，并默认开启 HTTP/2 ⇄ HTTP/3 切换。MASQUE 现在默认使用 HTTP/2；您自行选择的传输方式会被保留。
- **Psiphon CDN 边缘节点扫描器：** 为 Psiphon 的 CDN 模式查找可用的 CDN 边缘节点。
- **Aether Pro 设置：** 汇集 Aether 2.5.0 内核全部选项的高级设置中心，另含 Tor 和 Psiphon 的内核选项。
- **新的主屏幕外观「Psiphon」：** 全屏地图与滑动连接，可与原有外观任选。
- **连接详情：** 连接后显示入口 IP、端口和 SNI。
- **个性化：** 强调色选择器，以及使用强调色的设置分类图标。
- **消息与日志：** 应用内消息现在显示在屏幕顶部；内核日志改为可选记录（默认关闭），敏感信息会被隐去。
- **Android 防护：** 改进了防护保持（protection hold）、始终开启的 VPN（Always-on）处理，以及 VPN 被系统或其他应用接管时显示的提示。
- **已移除：** TLS 分片（TLS fragment）选项。

## 协议与路由

| 范围 | 选项 |
|---|---|
| 协议系列 | MASQUE、WireGuard（WARP）、GOOL、GOOL Classic、MIM |
| 其他连接引擎 | Tor、Psiphon、Lantern |
| 组合协议 | Psiphon、Tor 或 Lantern over WARP，以及 WARP over Psiphon、Tor 或 Lantern |
| 连接模式 | Android：VPN 隧道、本地 SOCKS5 代理；Windows：隧道（TUN）、代理、系统代理 |
| 应用路由 | 将应用加入隧道或从隧道中排除 |
| 混合路由 | 主路由和第二路由，以及域名和 IP/CIDR 规则 |
| Telegram 代理（Windows） | 供 Telegram Desktop 使用的本地 MTProto 代理，独立于 VPN |

以上列表不代表所有组合都能在每个平台使用，也不代表它们均已通过运行时测试。具体状态请查看[功能矩阵](docs/FEATURE_MATRIX.md)。

## 平台支持

| 平台 | 状态 | 说明 |
|---|---|---|
| Android 7+ | **主要平台** | 稳定版本通过 GitHub Releases 发布。 |
| Windows 10（1809+）/ 11 | **实验阶段** | 提供 x64 和 ARM64 安装程序，包含混合路由、系统代理模式、流量分析和 Telegram 代理；部分功能可能尚未完善或不够稳定。 |
| 其他桌面平台 | 开发中 | 不应假定其功能与 Android 完全一致。 |

## 下载

请从 **[GitHub Releases](https://github.com/CHAKCAAD/AETHONE/releases/latest)** 获取最新发布版本。

- **Android：** 根据设备架构选择 APK。大多数较新的 Android 手机适用 arm64-v8a。v1.0.7 提供 arm64-v8a、armeabi-v7a 和 x86_64 三种 APK，本版本不提供通用（universal）APK。
- **Windows：** 大多数 Intel/AMD 电脑选择 x64；Windows on ARM 设备选择 ARM64。Windows 版本仍为实验阶段。

请只从官方仓库下载。安装前请阅读发布说明，并核对发布页提供的校验和。

## 快速开始

1. 从 [GitHub Releases](https://github.com/CHAKCAAD/AETHONE/releases/latest) 下载适合设备的版本。
2. 安装并打开 AETHONE。
3. 选择连接模式和协议。
4. 检查路由设置，然后开始连接。

## 文档

| 文档 | 说明 |
|---|---|
| [功能矩阵](docs/FEATURE_MATRIX.md) | 功能清单、实现状态和验证记录。 |
| [本地构建指南（英文）](docs/LOCAL_BUILD.md) | 本地构建 Android 应用及原生组件。 |
| [混合路由](docs/hybrid-routing.md) | 混合路由的设计与行为。 |
| [Smart Auto 规格](docs/SMART_AUTO_SPEC.md) | 连接选择和恢复逻辑。 |
| [流量管理](docs/data-manager.md) | 按应用设置流量限制。 |
| [流量分析](docs/traffic-analytics.md) | 流量分析的设计与行为。 |
| [Windows Telegram 代理](docs/windows-telegram-proxy.md) | Windows 上 Telegram 代理的设计、路由、DNS 及与 Kill Switch 的配合。 |
| [Lantern ⇄ WARP 组合协议](docs/lantern-hybrid.md) | Lantern over WARP 与 WARP over Lantern。 |
| [Psiphon CDN 扫描器](docs/psiphon-cdn-scanner.md) | Psiphon CDN 模式的边缘节点扫描器。 |
| [Aether Pro 设置](docs/aether-pro-settings.md) | Pro 设置中心提供的全部 Aether 内核选项。 |
| [连接详情](docs/connection-details.md) | 连接后显示的入口 IP、端口和 SNI。 |
| [内核日志](docs/core-logs.md) | 可选的内核日志记录、存储上限与敏感信息隐去。 |
| [SNI 管理](docs/sni-manager.md) | SNI 设置与扫描。 |
| [更新器](docs/updater.md) | Android 应用内更新的设计与验证。 |

## 架构与依赖

AETHONE 的用户界面使用 Flutter 构建，并与多个原生组件协作。

| 组件 | 语言 | 用途 |
|---|---|---|
| [Aether](https://github.com/CluvexStudio/Aether) | Rust | 主连接引擎及协议集成。 |
| [Zeptun](https://github.com/Noisemux/zeptun) | Zig | 用户态 TUN 引擎，连接 Android VPN 与本地代理。 |
| [Radiance](https://github.com/getlantern/radiance) | Go | Lantern 连接引擎。 |
| [Psiphon Tunnel Core](https://github.com/Psiphon-Labs/psiphon-tunnel-core) | Go | Psiphon 网络组件。 |
| [Lyrebird](https://gitlab.torproject.org/tpo/anti-censorship/pluggable-transports/lyrebird) | Go | Tor 集成使用的可插拔传输。 |
| [tg-ws-proxy](https://github.com/Flowseal/tg-ws-proxy) | Python | Windows Telegram 代理的核心（本地 MTProto 代理）。 |

Aether 在应用进程内运行，Zeptun 通过 JNI 调用，Lantern 则作为独立进程运行。Lantern 的部分集成参考并改编自 [MSN-GUARD](https://github.com/mbm110/MSN-GUARD)。在 Windows 上，Telegram 代理作为独立进程运行：它由 AETHONE 启动器和固定版本的 tg-ws-proxy 核心组成，并使用 PyInstaller 打包。

各组件的版本和修订由仓库构建配置管理。许可证详情请参阅 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) 和 [licenses](licenses/) 目录。

## 从源代码构建

完整的 Android 构建除了 Flutter 之外，还需要 Rust、Go 和 Zig 原生组件。

~~~bash
git clone https://github.com/CHAKCAAD/AETHONE.git
cd AETHONE
flutter pub get
flutter analyze
flutter test
~~~

打包 APK 之前，需要使用 scripts/build_native.sh 和 scripts/build_lantern.sh 为目标 ABI 构建原生组件。

英文构建指南：[docs/LOCAL_BUILD.md](docs/LOCAL_BUILD.md)。

## 安全与项目状态

AETHONE 仍在积极开发中，Android 是主要平台；Windows 客户端仍处于实验阶段。

项目集成了 Android VPN 控制和 Kill Switch。基于 WFP 的 Windows Kill Switch 仍在开发中，尚未向用户启用，因此在 Windows 上请勿依赖 Kill Switch。实际安全行为取决于操作系统设置、路由模式以及当前运行的组件。项目文档会分别记录功能是否实现以及是否完成验证；代码中存在某项功能，并不等于它已在所有设备上得到验证。

目前尚未完成所有路由配置下的真机流量泄漏测试。在高风险环境中使用前，请先阅读[功能矩阵](docs/FEATURE_MATRIX.md)、版本说明和安全文档。

问题反馈和功能建议请提交至 [GitHub Issues](https://github.com/CHAKCAAD/AETHONE/issues)，也可以通过 [Telegram 频道](https://t.me/AETHONE) 联系项目。

## 致谢

感谢 Aether、Zeptun、Lantern、Psiphon、Lyrebird 及其他开源项目的作者和维护者。AETHONE 建立在这些项目的成果之上。

Windows Telegram 代理基于 Flowseal 的 [tg-ws-proxy](https://github.com/Flowseal/tg-ws-proxy)，依据 MIT 许可证使用，并固定在 v1.12.0 版本（提交 `3fc8b9ee984fc36f52d59b2323735dc8d681864d`）。衷心感谢 Flowseal 及 tg-ws-proxy 的所有贡献者，正是他们的工作让这项功能成为可能。该代理使用 [PyInstaller](https://pyinstaller.org/) 打包；PyInstaller 采用 GPL-2.0-or-later 许可证，其引导程序（bootloader）附带例外条款，允许将其嵌入打包后的程序并随之分发，而不受该许可证的限制。详情请参阅 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。

## 许可证

AETHONE 根据 **GNU Affero General Public License v3.0（AGPL-3.0）** 发布。第三方组件仍遵循各自的许可证。详情请查看 [LICENSE](LICENSE)、[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) 和 [licenses](licenses/) 目录。
