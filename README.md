<div align="center">

<img src="design/brand/readme-banner.svg" width="100%" alt="AETHONE — multi-protocol tunnel and proxy client">

**A multi-protocol tunnel and proxy client for Android**

<p align="center">
  <a href="https://t.me/AETHONE"><img src="design/brand/telegram.svg" width="96" height="28" align="middle" alt="AETHONE on Telegram"></a>&nbsp;&nbsp;
  <a href="https://github.com/CHAKCAAD/AETHONE/releases/latest"><img src="design/brand/releases.svg" width="96" height="28" align="middle" alt="Latest AETHONE releases"></a>&nbsp;&nbsp;
  <a href="LICENSE"><img src="design/brand/license.svg" width="96" height="28" align="middle" alt="GNU AGPL-3.0 license"></a>
</p>



[🇬🇧 English](README.md) · [🇮🇷 فارسی](README.fa.md) · [🇷🇺 Русский](README.ru.md) · [🇨🇳 简体中文](README.zh-CN.md) · [🇹🇲 Türkmençe](README.tk.md)

</div>

---

## Overview

AETHONE brings multiple connectivity engines and transport technologies together in one interface. It makes advanced tunneling and proxy configurations easier to manage without requiring users to operate each underlying component separately.

Android is the primary platform. A Windows client is also available, but remains **experimental**.

## Key features

- **Multi-protocol connectivity** — integrations for technologies including MASQUE, WireGuard (WARP), GOOL, MIM, Tor, Psiphon, and Lantern, plus combined protocols such as Lantern over WARP and WARP over Lantern.
- **Hybrid routing** — combine protocol paths and choose which apps use the secondary route, with domain- and IP-based rules. Available on Android and Windows.
- **Tunnel and proxy modes** — use Android's VPN tunnel or a local SOCKS5 proxy. On Windows, choose Tunnel, Proxy, or System Proxy mode.
- **Per-app routing** — include selected apps in the tunnel or exclude them, depending on the selected mode.
- **Smart Auto** — score connection routes using network-specific history, include Psiphon as a candidate, switch MASQUE between HTTP/2 and HTTP/3 when needed, and recover from short interruptions.
- **Telegram Proxy (Windows)** — a built-in local MTProto proxy for Telegram Desktop that runs independently of the VPN, with a one-click «Open in Telegram» setup.
- **Traffic Analytics** — per-app and per-network usage with a daily chart and trend. On Android, you can also set per-app usage limits for mobile data, Wi-Fi, and roaming.
- **SNI tools** — manage custom SNI values and run connection scans. A one-tap edge scanner is available for Psiphon's CDN mode.
- **Connection details** — after connecting, see the entry IP, port, and SNI of the active connection.
- **Quick access** — control connections through the home-screen widget, Quick Settings tile, and notification.
- **Localized interface** — Persian, English, Russian, Simplified Chinese, and Turkmen.

Feature availability can vary by platform and release. See the [Feature Matrix](docs/FEATURE_MATRIX.md) for implementation and verification details.

## What's new in v1.0.7

- **Windows Telegram Proxy** — a local MTProto proxy for Telegram Desktop, separate from the VPN. It keeps working while the VPN is connected in System Proxy or TUN mode, falls back to Cloudflare-fronted routes when Telegram's servers cannot be reached directly, and resolves names with its own DNS and DNS over HTTPS. It listens on port 1443 by default (the port can be changed), can start together with AETHONE when Windows starts, and its usage appears in the Data Manager.
- **Windows routing** — a new per-flow routing engine brings hybrid routes and per-app tunneling to Windows, together with the new System Proxy mode.
- **Windows Traffic Analytics** — per-app and per-network usage, a daily chart, and a usage trend.
- **Lantern over WARP and WARP over Lantern** — two new combined protocols on Android and Windows.
- **Smarter Auto mode** — route scoring and recovery, Psiphon as an Auto candidate, and HTTP/2 ⇄ HTTP/3 switching on by default. MASQUE now uses HTTP/2 by default; a transport you chose yourself is kept.
- **Psiphon CDN edge scanner** — finds working CDN edges for Psiphon's CDN mode.
- **Aether Pro settings** — an expert settings hub with the options of the Aether 2.5.0 core, plus core options for Tor and Psiphon.
- **New home look «Psiphon»** — a full-screen map with slide-to-connect, alongside the existing looks.
- **Connection details** — entry IP, port, and SNI after connecting.
- **Personalization** — an accent color picker and accent-colored settings category icons.
- **Messages and logs** — in-app messages now appear at the top of the screen; core logs are optional (off by default) and sensitive values are redacted.
- **Android protection** — improvements to the protection hold, Always-on VPN handling, and the notice shown when another app or the system takes over the VPN.
- **Removed** — the TLS fragment option.

## Protocols and routing

| Area | Options |
|---|---|
| Protocol families | MASQUE, WireGuard (WARP), GOOL, GOOL Classic, MIM |
| Additional connectivity engines | Tor, Psiphon, Lantern |
| Combined protocols | Psiphon, Tor, or Lantern over WARP, and WARP over Psiphon, Tor, or Lantern |
| Connection modes | Android: VPN tunnel and local SOCKS5 proxy. Windows: Tunnel (TUN), Proxy, and System Proxy |
| App routing | Include or exclude apps from the tunnel |
| Hybrid routing | Main and secondary routes, with domain and IP/CIDR rules |
| Telegram Proxy (Windows) | Local MTProto proxy for Telegram Desktop, independent of the VPN |

This list describes integrations exposed by the project. It does not imply that every combination is available on every platform or has passed every runtime test. Check the [Feature Matrix](docs/FEATURE_MATRIX.md) for the current status.

## Platform support

| Platform | Status | Notes |
|---|---|---|
| Android 7+ | **Primary platform** | Stable release channel; APKs are published on GitHub Releases. |
| Windows 10 (1809+) / 11 | **Experimental** | x64 and ARM64 installers are available, with hybrid routing, System Proxy mode, Traffic Analytics, and the Telegram Proxy. Some features may be incomplete or unreliable. |
| Other desktop targets | In development | Do not assume feature parity with Android. |

## Download

Get the latest published builds from **[GitHub Releases](https://github.com/CHAKCAAD/AETHONE/releases/latest)**.

- **Android:** choose the APK that matches your device architecture. arm64-v8a is suitable for most modern Android phones. v1.0.7 provides arm64-v8a, armeabi-v7a, and x86_64 APKs; there is no universal APK in this release.
- **Windows:** choose x64 for most Intel/AMD PCs or ARM64 for Windows-on-ARM devices. The Windows client is experimental.

Download only from the official repository. Review the release notes and verify the checksums published with each release before installing.

## Getting started

1. Download the build for your platform from [GitHub Releases](https://github.com/CHAKCAAD/AETHONE/releases/latest).
2. Install and open AETHONE.
3. Choose a connection mode and protocol.
4. Review the routing options that apply to your setup, then connect.

For platform-specific installation notes and known limitations, read the release notes before upgrading.

## Documentation

| Guide | Description |
|---|---|
| [Feature Matrix](docs/FEATURE_MATRIX.md) | Feature inventory, implementation status, and verification notes. |
| [Local Build Guide — English](docs/LOCAL_BUILD.md) | Build the Android app and native components locally. |
| [Local Build Guide — فارسی](docs/LOCAL_BUILD_FA.md) | راهنمای ساخت محلی برای کاربران فارسی‌زبان. |
| [Hybrid Routing](docs/hybrid-routing.md) | Hybrid-routing design and behavior. |
| [Hybrid Routing UX](docs/hybrid-routing-ux.md) | Routing interface and user-flow notes. |
| [Smart Auto Specification](docs/SMART_AUTO_SPEC.md) | Smart Auto selection and recovery design. |
| [Data Manager](docs/data-manager.md) | Per-app usage limits and data-management behavior. |
| [Traffic Analytics](docs/traffic-analytics.md) | Usage analytics design and behavior. |
| [Windows Telegram Proxy](docs/windows-telegram-proxy.md) | Telegram Proxy design, routing, DNS, and Kill Switch behavior on Windows. |
| [Lantern ⇄ WARP hybrids](docs/lantern-hybrid.md) | Lantern over WARP and WARP over Lantern. |
| [Psiphon CDN scanner](docs/psiphon-cdn-scanner.md) | The edge scanner for Psiphon's CDN mode. |
| [Aether Pro settings](docs/aether-pro-settings.md) | Every Aether core option exposed in the Pro settings hub. |
| [Connection details](docs/connection-details.md) | Entry IP, port, and SNI shown after connecting. |
| [Core logs](docs/core-logs.md) | Optional core log capture, storage limits, and redaction. |
| [SNI Manager](docs/sni-manager.md) | SNI management and scanner documentation. |
| [Updater](docs/updater.md) | Android in-app update design and verification. |
| [Settings Migration](docs/settings-migration.md) | Settings backup format and migration constraints. |
| [Third-party notices](THIRD_PARTY_NOTICES.md) | Notices and licenses for bundled components. |

## Architecture and dependencies

AETHONE combines a Flutter application with native networking components.

| Component | Language | Purpose |
|---|---|---|
| [Aether](https://github.com/CluvexStudio/Aether) | Rust | Main connectivity engine and protocol integrations. |
| [Zeptun](https://github.com/Noisemux/zeptun) | Zig | Userspace TUN engine and Android VPN-to-proxy bridge. |
| [Radiance](https://github.com/getlantern/radiance) | Go | Lantern connectivity engine. |
| [Psiphon Tunnel Core](https://github.com/Psiphon-Labs/psiphon-tunnel-core) | Go | Psiphon networking component. |
| [Lyrebird](https://gitlab.torproject.org/tpo/anti-censorship/pluggable-transports/lyrebird) | Go | Pluggable transports used by Tor integrations. |
| [tg-ws-proxy](https://github.com/Flowseal/tg-ws-proxy) | Python | Core of the Windows Telegram Proxy (local MTProto proxy). |

The Flutter interface coordinates these components. Aether is integrated in-process, Zeptun is accessed through JNI, and Lantern runs as a separate process. Part of the Lantern integration is adapted from [MSN-GUARD](https://github.com/mbm110/MSN-GUARD). On Windows, the Telegram Proxy runs as its own process: an AETHONE launcher around the pinned tg-ws-proxy core, packaged with PyInstaller.

Component revisions are controlled by the repository's build configuration. For licensing details, consult [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) and the [licenses directory](licenses/).

## Build from source

The Android build combines Flutter with native Rust, Go, and Zig components. Building only the Flutter layer is not sufficient for a fully working APK.

~~~bash
git clone https://github.com/CHAKCAAD/AETHONE.git
cd AETHONE
flutter pub get
flutter analyze
flutter test
~~~

Build the native components for the target ABI before packaging the APK. The repository provides scripts/build_native.sh and scripts/build_lantern.sh for this purpose.

See the [English local build guide](docs/LOCAL_BUILD.md) for the toolchain, Android NDK setup, native build steps, and packaging instructions. On Windows, the native scripts require a Bash environment such as Git Bash or WSL.

## Security and project status

AETHONE is under active development. Android is the primary platform; the Windows client is experimental.

The project includes Android VPN controls and a Kill Switch integration. A WFP-based Kill Switch for Windows is in development and is not yet enabled for users, so do not rely on a Kill Switch on Windows. Security behavior depends on Android system settings, the selected routing mode, and the active components. Project documentation records implementation and test status separately; a feature being present in the code does not by itself prove runtime behavior on every device.

Real-device traffic-leak testing has not been fully established for every routing configuration. Review the [Feature Matrix](docs/FEATURE_MATRIX.md), release notes, and security documentation before relying on a configuration in a high-risk environment.

For general bugs and feature requests, use [GitHub Issues](https://github.com/CHAKCAAD/AETHONE/issues). For security-sensitive reports, avoid posting exploit details or sensitive information in a public issue. You can also reach the project through the [Telegram channel](https://t.me/AETHONE).

## Acknowledgements

AETHONE builds on the work of the Aether, Zeptun, Lantern, Psiphon, Lyrebird, and other open-source communities. We are grateful to their authors and maintainers for making their work available.

The Windows Telegram Proxy is based on [tg-ws-proxy](https://github.com/Flowseal/tg-ws-proxy) by Flowseal, used under the MIT License and pinned to v1.12.0 (commit `3fc8b9ee984fc36f52d59b2323735dc8d681864d`). Our sincere thanks to Flowseal and all tg-ws-proxy contributors for their work, which made this feature possible. The proxy is packaged with [PyInstaller](https://pyinstaller.org/), licensed under GPL-2.0-or-later; its bootloader carries an exception that allows it to be embedded in and distributed with the packaged program without restrictions from that license. See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

## License

AETHONE is distributed under the **GNU Affero General Public License v3.0 (AGPL-3.0)**. Third-party components remain subject to their respective licenses. See [LICENSE](LICENSE), [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md), and the [licenses directory](licenses/).
