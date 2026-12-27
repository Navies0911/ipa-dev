# LobeChamber

**LobeChamber** is a clean, fast, native SwiftUI iOS client for self-hosted **LobeHub (v2.3.6+)**, inspired by the calm control-room aesthetic of [OpenChamber](https://github.com/openchamber/openchamber).

**LobeChamber** 是一款专为自托管 **LobeHub（v2.3.6+）** 打造的原生 SwiftUI iOS 客户端，视觉与交互灵感源自 [OpenChamber](https://github.com/openchamber/openchamber)，通过 GitHub Actions 自动构建为**无签名 `.ipa`**，方便个人自签名安装使用。

---

## Features / 核心特性

- **Native SwiftUI & iOS 16.5+ Ergonomics / 原生流畅体验**：Pure SwiftUI (`ObservableObject`), 120Hz scrolling, interactive keyboard dismissal, haptics, Dynamic Type, and `QuickLook` file previews. Supports iOS 16.5 through iOS 17, 18, and 26+ (with adaptive Liquid Glass on iOS 26+ for transient floating chrome).
- **Compact 3-Surface Shell / 三面紧凑布局**：
  - **Left Drawer / 左侧抽屉**：Online/offline device strip, `Status | Project` grouping toggle, clean single-occurrence status groups (**Attention · Running · Completed · Failed · Pinned · Recent** — no duplicate running banner!), immediate prompt-based topic naming, and project management.
  - **Center Chat / 主对话流**：56pt header with context-usage ring, flat editorial Markdown + GFM tables + Vitesse syntax highlighting, collapsible reasoning traces, *"muted verb, bright argument"* tool cards, offline-bundled **KaTeX & Mermaid** + sandboxed HTML/SVG artifact previews, voice dictation, prompt polish, and smart stick-to-bottom streaming.
  - **Right Workspace Drawer / 右侧远程工作区**：Supervise online LobeHub-connected dev machines (`Status`, `Changes` git diff, `Files` tree & viewer, `Terminal` with touch keys); cleanly switches to read-only cached mode with *"Continue in Cloud"* when a machine is offline.
- **Two Refined Themes / 两套主题**：**Porcelain** (warm paper & obsidian ink, terracotta accent) and **Studio** (cool porcelain & graphite, cobalt accent), both supporting System / Light / Dark modes.
- **Zero Hardcoded Server / 隐私与安全**：Server URL and Better-Auth session cookies are entered at runtime and stored exclusively in your iPhone **Keychain**. Zero analytics, zero tracking, zero hardcoded endpoints.
- **Offline Cache & Search / 离线缓存与检索**：Local SQLite (WAL + FTS5 via `GRDB.swift`) keeps recent conversations, projects, devices, and messages searchable even offline.

---

## Screenshots / 界面预览

> *Screenshots (Light & Dark, iPhone & iPad) will be added after the first release build.*

| Sessions Drawer | Active Chat | Remote Workspace |
| :---: | :---: | :---: |
| *Coming soon* | *Coming soon* | *Coming soon* |

---

## Architecture / 架构与依赖

See [docs/DESIGN.md](docs/DESIGN.md) for the full design and protocol notes.

- **Minimum iOS:** `16.5` (single app target, no extensions in v1 to stay compatible with free Apple ID 10-App-ID limits and TrollStore `16.5 – 16.6.1 & 17.0`).
- **Project Generator:** `XcodeGen` (`project.yml`)
- **SwiftPM Dependencies (only 2):**
  - `swiftlang/swift-markdown` `0.9.0`
  - `groue/GRDB.swift` `7.12.1`
- **Offline Web Assets:** Pinned `katex@0.16.22` (JS/CSS/`woff2`) and `mermaid@12.4.1`, fetched during CI by `scripts/fetch-web-assets.sh` (with graceful monospace fallback if unavailable).
- **Backend Compatibility:** Works out of the box with self-hosted LobeHub `2.3.6+` (`/trpc/lambda/*`, Better-Auth email/password or web login fallback, `/v2/ws` agent gateway dynamically discovered via `config.getGlobalConfig`, and built-in `project.*` / `device.*` APIs). No server modifications required.

---

## Install & Self-Signing Guide / 自签名安装指南

Download the latest `LobeChamber-<version>-unsigned.ipa` from **GitHub Releases** (or the latest **Actions** workflow artifact):

| Tool | Supported iOS | Notes |
| --- | --- | --- |
| **TrollStore** | iOS 16.5 – 16.6.1 & 17.0 | Permanent install, no renewal needed. Share `.ipa` directly to TrollStore. |
| **SideStore / AltStore** | iOS 16.5 – 26+ | Works with a free Apple ID (7-day auto-refresh over Wi-Fi; single-target bundle uses only 1 App ID). |
| **Sideloadly** | iOS 16.5 – 26+ | Connect iPhone via USB/Wi-Fi on Windows/macOS, drop `.ipa`, sign with your Apple ID. |
| **ESign / Feather** | iOS 16.5 – 26+ | Import `.ipa` and sign with your personal/developer certificate. |

On first launch, enter your self-hosted LobeHub URL (e.g. `https://your-lobehub.example.com`) and sign in with your account email and password (or use the built-in web login fallback).

> **Notifications note:** Local completion notifications work on all self-signed installs with zero paid entitlements. Remote APNs push and Live Activities require a paid Apple Developer certificate and are not enabled in unsigned v1 builds.

---

## Remote Dev Machine Setup / 远程开发机连接

LobeChamber reuses LobeHub's built-in Device Gateway (`device.*` RPC). To supervise a laptop or workstation from your phone:

1. Run **LobeHub Desktop** (signed in to the same server), **or** connect via **`@lobehub/cli`**:
   ```bash
   npm i -g @lobehub/cli
   lobehub login --server https://your-lobehub.example.com
   lobehub device start
   ```
2. Open LobeChamber's left drawer — your machine appears in the **Devices strip** with a green online dot.
3. Tap the device or open the right **Workspace drawer** to view active tasks, git diffs, project files, and terminal output. When the machine goes offline, it smoothly switches to read-only history.

*(Exact CLI subcommands may vary slightly across `@lobehub/cli` versions; run `lobehub --help` to confirm.)*

---

## Building from Source / 本地构建

Requires macOS with Xcode 26+ and [XcodeGen](https://github.com/yonaskolb/XcodeGen):

```bash
brew install xcodegen
bash scripts/fetch-web-assets.sh
xcodegen generate --spec project.yml
open LobeChamber.xcodeproj
```

CI builds run automatically on `macos-latest` via [`.github/workflows/ios-ipa.yml`](.github/workflows/ios-ipa.yml) on every push to `main`, `v*` tag (publishes a GitHub Release), or manual `workflow_dispatch`.

---

## License & Acknowledgments

- Inspired by the UI/UX design craft of [OpenChamber](https://github.com/openchamber/openchamber) (MIT).
- Built for [LobeHub](https://github.com/lobehub/lobe-chat).
- Independent, unofficial client project.
