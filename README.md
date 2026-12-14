<p align="center">
  <img src="README_assets/logo.png" alt="JoeBro Mobile" width="140">
</p>

<h1 align="center">JoeBro Mobile</h1>

<p align="center">
  The lean, local-first iPhone companion to JoeBro.<br>
  Connects straight to your own backend over LAN or Tailscale — no account, no cloud middleman.
</p>

<p align="center">
  <a href="https://github.com/joexk1/JoeBro-Mobile/stargazers"><img src="https://img.shields.io/github/stars/joexk1/JoeBro-Mobile?style=flat&logo=github&label=stars" alt="GitHub stars"></a>
  <a href="https://github.com/joexk1/JoeBro-Mobile/releases/latest"><img src="https://img.shields.io/github/v/release/joexk1/JoeBro-Mobile?style=flat&label=release" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/platform-iOS-lightgrey?style=flat&logo=apple" alt="Platform: iOS">
  <a href="LICENSE"><img src="https://img.shields.io/github/license/joexk1/JoeBro-Mobile?style=flat" alt="License: GPLv3"></a>
  <a href="https://github.com/joexk1/JoeBro-Mobile/commits/main"><img src="https://img.shields.io/github/last-commit/joexk1/JoeBro-Mobile/main?style=flat&label=last%20commit" alt="Last commit"></a>
</p>

<p align="center">
  <a href="https://joebro.pages.dev/"><b>joebro.pages.dev</b></a> ·
  <a href="https://github.com/joexk1/JoeBro"><b>Mac app</b></a> ·
  <a href="https://github.com/joexk1/joebro-plugins"><b>Plugins</b></a> ·
  <a href="https://github.com/joexk1/JoeBro-Legacy"><b>Legacy JoeBro</b></a>
</p>

---

**JoeBro Mobile 2.0 has evolved:** de-bloated to two focused tabs (**Personal Agent** and **Agents**), backed by one unified local backend shared with your Mac, with instant local **Live Voice**, 120Hz smooth scrolling, and rich theming.

> Looking for the previous 4-tab workspace version? **[Legacy JoeBro](https://github.com/joexk1/JoeBro-Legacy)** hosts the final workspace releases for macOS, iOS, and Rust.

![Every theme, in your pocket](README_assets/plates/ios-plate-theming.png)

## What's inside

- **Personal Agent + Local Live Voice:** One shared personal agent synced with your Mac. Bring your own local models (Ollama, LM Studio, `localinf`) or your own API keys, plus tap the lightning bolt for hands-free local Live Voice with the Living ASCII orb.
- **Own your orchestration:** Watch and steer **Claude Code, Codex, OpenCode, and Antigravity** sessions live from your pocket — queue follow-ups, switch permission modes, and approve prompts inline, from the lock screen, or in the Dynamic Island.
- **Shared memory & MCPs:** Everything your agents learn and every MCP tool you wire up stays local on your own machine.
- **Rich theming:** Custom photo wallpapers, variable glass opacity, colour palettes, animated ASCII header scenes, and crisp light/dark mode.
- **No account, no cloud server, no telemetry:** Source release — your bundle ID, your signing team, and your push key stay yours.

---

## What you need

- A Mac (or Linux/Raspberry Pi host) running **JoeBro 2.0**
- An iPhone on iOS 26 (or matching Xcode SDK)
- Xcode and an Apple ID (a free Apple ID is enough to build to your own phone; a paid Apple Developer account is only needed for push notifications)
- Tailscale (optional, recommended for using JoeBro away from home)

---

## Setup

1. Clone this repository.
2. Copy `Config/Local.xcconfig.example` to `Config/Local.xcconfig`.
3. Set `DEVELOPMENT_TEAM` (your 10-character Apple Team ID) and `BUNDLE_ID_PREFIX` (e.g. `com.yourname.joebro`). The Dynamic Island widget, Share extension, and App Group all derive from that prefix.
4. Open `JoeBroMobile.xcodeproj`, pick your iPhone, and press Run.

`Local.xcconfig` is gitignored — never commit it.

---

## Pairing

1. On your Mac, open **Settings → Mobile** and enable **Let my phone connect**.
2. Open JoeBro Mobile on your iPhone and scan the QR code (or paste the pairing link / token manually).
3. Your pairing token is stored only in the iOS Keychain on that phone. Use **Rotate token** on the Mac at any time to revoke access.

---

## License

GPL-3.0. See [LICENSE](LICENSE).
