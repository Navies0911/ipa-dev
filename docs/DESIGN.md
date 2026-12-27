# LobeChamber — Architecture & Design Specification

LobeChamber is a native SwiftUI iOS client for self-hosted **LobeHub (v2.3.6+)**, inspired by the calm, high-craft control-room aesthetics of [OpenChamber](https://github.com/openchamber/openchamber). It targets **iOS 16.5+** (supporting iOS 16.5 through iOS 26+) as a single unsigned app bundle suitable for personal self-signing (TrollStore, SideStore, AltStore, Sideloadly, ESign, Feather).

---

## 1. Design Principles

1. **Controls stand up, layout lies flat.** Interactive controls and the composer carry a subtle 0.5pt hairline edge, lit top sheen, and soft shadow (double hairlines in dark mode: dark outer + faint light inner). Cards, list rows, and grouped tiles use flat borderless tone steps — never a bordered box inside another bordered box.
2. **Opaque persistent overlays, blurred transient overlays.** The floating dual-tier composer stays **opaque** above the scrolling transcript so streaming tokens never trigger per-frame backdrop blur redraws. Transient menus, popovers, and the jump-to-bottom pill use translucent glass (`.glassEffect` on iOS 26+, `.ultraThinMaterial` on iOS 16.5–18).
3. **Color carries state — and only state.**
   - **Blue (`statusRunning`):** actively streaming / running.
   - **Amber (`statusAttention`):** waiting on human input / approval, or uncommitted dirty indicator.
   - **Green (`statusCompleted`):** finished with unread output, or device online dot.
   - **Red (`statusError`):** failed run or destructive action.
   - *One state per spot:* when a run waits on user approval, its running spinner yields to the amber mark.
   - Secondary text stays at **≥ 4.5:1** contrast at full strength (no stacked alpha transparency).
   - Two intentional non-state tints remain: the warm-tinted user message bubble and distinct non-green inline code pills.
4. **Stability & vertical discipline.** Context rows added to the composer (attachments, edit banners, draft pickers) grow **upward** away from the thumb. Tool activity rows use a muted verb paired with a bright primary argument. Long file paths lead with the full filename and show the muted parent folder below.
5. **Battery-friendly shared motion.** Long-lived status indicators share one low-frequency clock (`4 Hz` spinner, `1 Hz` blinking dots and elapsed timers) that pauses automatically when the app enters the background. Transitions use two crisp springs: popup `(duration: 0.24, bounce: 0.08)` and layout `(duration: 0.20, bounce: 0)`.

---

## 2. Information Architecture

- **iPhone (compact 3-surface shell):**
  - **Left — Sessions Drawer:** Search / New Chat / Settings header, horizontal online/offline **Devices strip** (`Cloud` + registered devices), `Status | Project` segmented toggle, and single-occurrence status grouping (**Attention → Running → Completed → Failed → Pinned → Recent**, hiding empty groups — no duplicate top running box!). In Project mode, collapsed projects bubble tiny status micro-dots.
  - **Center — Active Chat:** Consistent 56pt top bar (`[Drawer] [Title ▾] [Context Ring] [Workspace]`), flat full-width editorial assistant flow, warm right-aligned user bubbles, collapsible reasoning trace, tool activity cards, inline S3 file cards (`QuickLook`), lazy sandboxed `WKWebView` cards for math/Mermaid/HTML/SVG artifacts, smart stick-to-bottom scrolling, and the opaque dual-tier floating composer.
  - **Right — Remote Device Workspace Drawer:** Single 56pt header combining back/close with an active-pill tab strip: **Status** (machine overview, active tasks, follow-up dispatch), **Changes** (git working-tree status & unified diff viewer), **Files** (directory browser & syntax-highlighted preview), and **Terminal** (ANSI log/output viewer with touch accessory bar). When a device is offline, shows a clear read-only banner with a one-tap *"Continue in Cloud"* option.
- **iPad (regular width):** Adapts to `NavigationSplitView` with a collapsible trailing `.inspector` on iOS 17+ (and a collapsible trailing sidebar panel on iOS 16.5) for the workspace drawer.

---

## 3. Theme Presets

| Preset | Light Canvas | Dark Canvas | Accent | Character |
|---|---|---|---|---|
| **Porcelain** *(default)* | `#FCFBF8` | `#11100F` | `#B55017` / `#DE7E49` | Warm paper & obsidian ink with terracotta accent |
| **Studio** *(optional)* | `#FCFCFD` | `#13161C` | `#2563EB` / `#60A5FA` | Cool porcelain & graphite with cobalt accent |

Both presets share the Vitesse-inspired syntax highlighting palette and semantic status colors.

---

## 4. Technical Architecture

- **UI & State:** Pure SwiftUI + `ObservableObject` + `async/await` (`SWIFT_VERSION: 5.9`, `SWIFT_STRICT_CONCURRENCY: minimal`, iOS 16.5+).
- **Project Generation:** [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`project.yml`) — no `.xcodeproj` tracked in Git.
- **SwiftPM Dependencies (2 pinned packages):**
  - `swiftlang/swift-markdown` `0.9.0` — official GFM AST parser.
  - `groue/GRDB.swift` `7.12.1` — SQLite WAL cache with FTS5 instant offline search.
- **Backend Protocol (Zero Server Changes, Phase 1):**
  - **Auth:** Better-Auth email/password (`POST /api/auth/sign-in/email`) with `WKWebView` web login fallback. Session cookies are persisted in the iOS Keychain and rotated automatically from `Set-Cookie` headers. The server URL is entered strictly at runtime (never hardcoded).
  - **RPC:** LobeHub `/trpc/lambda/<procedure>?batch=1` using SuperJSON framing (covers `config`, `user`, `aiProvider`, `agent`, `topic`, `message`, `aiAgent`, `aiChat`, `project`, `projectWorkingDirectory`, `device`, `connector`, `file`, `upload`, `knowledgeBase`, `userMemory`).
  - **Streaming:** Dynamically reads `serverConfig.agentGatewayUrl` from `config.getGlobalConfig`, connects to `/v2/ws?token=&clientId=` (falling back to `/ws?operationId=` if needed) with `URLSessionWebSocketTask.maximumMessageSize = 4 MiB`, client-side `operationId` filtering, token refresh on auth expiry, and step-aware `snapshotSeq` reset.
  - **Files & Previews:** Presigned S3 uploads (`files/YYYY-MM-DD/<sha256>.<ext>`), HEIC-to-JPEG transcoding, and authenticated download into native `QuickLook` / `ShareLink`.
  - **Offline Math & Diagrams:** `scripts/fetch-web-assets.sh` bundles pinned KaTeX and Mermaid (including `.woff2` fonts via a folder reference) into `WebAssets/`. Sandboxed `WKWebView` cards enforce a strict CSP (`default-src 'none'`), block external navigation, restrict JS height callbacks to the main frame, and gracefully fall back to readable monospace text if assets are absent.
