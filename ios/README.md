# PiGo Mobile: pi-dashboard for iPhone & iPad

A native SwiftUI client for [pi-agent-dashboard](https://github.com/BlackBeltTechnology/pi-agent-dashboard).
It talks to an existing dashboard server (for example one exposed at `https://pi.example.com`)
through the server's **public, unmodified** API. No server changes are needed.

> This folder is fork-only. Nothing outside `ios/` is modified, so
> `git pull upstream develop` always merges cleanly.

## Features

- **Secure pairing**: scan the dashboard's pairing QR code, then approve the 8-digit code on the desktop.
  The server's Ed25519 identity is pinned. The bearer token lives in the Keychain, and each
  WebSocket connect uses a single-use ticket.
- **Sessions**: live list grouped by folder, with status (working / needs you / unread / crashed),
  model, cost, context gauge, git branch and background processes. Includes search, pull to refresh,
  swipe actions and a "Show ended" toggle.
- **Live chat**: streaming text, collapsible reasoning, each turn's tool calls folded into one step
  list, live `bash` output, tool images, diffs, Markdown tables and code blocks with copy.
  Earlier history loads on scroll.
- **Control**: send, steer a running agent or queue a follow-up (edit, move to top, cancel);
  stop, resume, fork, retry and end; switch model and thinking level; slash commands, `@file`
  mentions, `!shell` and photo attachments. Retry and "Send again" resend without retyping.
- **Questions**: answer the agent's `ask_user` / confirm / select / multiselect / input prompts,
  including multi-step forms, inline.
- **Themes**: Midnight (default), Ocean, Coral, Saffron and Rose, each with light and dark variants and
  status colours (info / success / alert / failure) tuned to the accent. Picking a theme in
  Settings ▸ Theme also switches the Home Screen icon (alternate app icons).
- **Demo mode**: "Try the demo" on the pairing screen runs four simulated sessions with no server
  (used for App Review and the store screenshots).
- **iPad**: sidebar + detail split view, all orientations, multiple windows.
- Auto-reconnect with backoff. On reconnect only missed events are replayed (`subscribe { lastSeq }`).

## Build

Requirements: Xcode 15.3+ (iOS 17 SDK) and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
brew install xcodegen
cd ios
xcodegen generate
open PiDashboard.xcodeproj
```

To run on a device, pick your team under *Signing & Capabilities* (or set `DEVELOPMENT_TEAM` in
`project.yml`), then Run. Tests: `xcodebuild test -scheme PiDashboard -destination 'platform=iOS Simulator,name=iPhone 15'`.

## Pairing your phone

Step-by-step guide with screenshots: [docs/PAIRING.md](docs/PAIRING.md) (also linked from the app's first screen).

A new session that won't start (projects with a slow first-run setup): [docs/SESSIONS.md](docs/SESSIONS.md).

1. On the server, check that an https address is advertised. Either set `publicBaseUrls`
   (Settings ▸ Gateway), e.g. `https://pi.example.com`, or run a tunnel.
2. On the desktop dashboard open **Settings ▸ Gateway ▸ Connect a device**. A QR code appears.
3. In the app tap **Scan QR code** and point the camera at it. You can also paste the link.
4. The app shows an 8-digit code. Type it into the approval dialog on the desktop and pick a tier
   (`operate` lets the phone send prompts).
5. To revoke the device later, go to Settings ▸ Security ▸ Paired Devices on the dashboard.

## How it talks to the server

```mermaid
sequenceDiagram
    participant App
    participant Server
    App->>Server: POST /api/pair/challenge {nonce}
    Server-->>App: {fingerprint, publicKey, signature}
    Note over App: verify Ed25519 sig + pinned fingerprint
    App->>Server: POST /api/ws-ticket {scope:"browser"} (Bearer)
    Server-->>App: {ticket}
    App->>Server: wss /ws?ticket=…
    Server-->>App: sessions_snapshot, session_updated, …
    App->>Server: subscribe {sessionId, lastSeq}
    Server-->>App: event_replay / event (message_update, tool_execution_*, …)
    App->>Server: send_prompt / abort / prompt_response
```

| Path | Purpose |
|---|---|
| `PiDashboard/DesignSystem/` | `Theme` (reads the current `AppTheme` from `ThemeStore`), the five palettes, shared pieces (cards, chips, code block, primary button) |
| `PiDashboard/Core/Networking/` | REST client, pairing payload + pairing flow, Keychain-backed server list |
| `PiDashboard/Core/Security/` | Keychain, Ed25519 server identity + device key, base64url |
| `PiDashboard/Core/Live/` | WebSocket connection, `DashboardStore` (app state), `TranscriptReducer` (events → chat rows) |
| `PiDashboard/Core/Models/` | `JSONValue`, `SessionInfo`, chat item types, `PendingPrompt` |
| `PiDashboard/Features/` | SwiftUI screens: Pairing, Sessions, Chat, Settings |
| `PiDashboardTests/` | Reducer + pairing/identity unit tests |

The protocol is decoded into a dynamic `JSONValue`, and unknown frames and fields are ignored.
New upstream releases therefore keep working, and new features can be wired in one at a time.
The upstream source of truth is `packages/shared/src/browser-protocol.ts`.

## Not yet (ideas)

Push notifications (the server supports FCM/webhook transports; issue #13), and terminals,
the file editor and the OpenSpec board (issue #14).

## Debugging the event stream

Debug builds can record every frame the app receives (long strings clipped):

```bash
SIMCTL_CHILD_PI_EVENT_LOG=1 xcrun simctl launch booted com.gitrealm.pimobile
cat "$(xcrun simctl get_app_container booted com.gitrealm.pimobile data)/tmp/pi-events.jsonl"
```

## App Store

`AppStore/` holds the store listing (`LISTING.md`), privacy policy (`PRIVACY.md`), icon proposals and
design mock-ups. Screenshots are taken from the demo in Midnight, on the iPhone 6.9" and iPad 13"
simulators. Debug builds accept `-PiDemo` (start the demo) and `-PiOpen <session-id>`:

```bash
xcrun simctl launch booted com.gitrealm.pimobile -PiDemo -PiOpen demo-dark-mode
xcrun simctl io booted screenshot ~/Desktop/shot.png
```

Theme icons: `Resources/Assets.xcassets/AppIcon*.appiconset`. `AppIcon` (Midnight) is the primary icon;
the others are listed in `ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES` in `project.yml`.

## Branches, upstream sync & releases

`main` is PiGo Mobile (default branch). `develop` is a pure mirror of upstream
`BlackBeltTechnology/pi-agent-dashboard@develop`. A daily operator run syncs
upstream, checks the server protocol the app depends on, merges via PR and
cuts a `mobile-vX.Y.Z` GitHub release:

```bash
ios/ops/daily.sh
```

Manual: [ops/README.md](ops/README.md). Local-LLM operator prompt: [ops/QWEN_PROMPT.md](ops/QWEN_PROMPT.md).
