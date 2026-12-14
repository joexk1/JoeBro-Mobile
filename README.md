<p align="center">
  <img src="README_assets/logo.png" alt="JoeBro Mobile" width="140">
</p>

<h1 align="center">JoeBro Mobile</h1>

<p align="center">
  The iPhone companion to JoeBro.<br>
  Connects straight to your own backend over LAN or Tailscale. No account, no server in between.
</p>

<p align="center">
  <a href="https://github.com/joexk1/JoeBro-Mobile/stargazers"><img src="https://img.shields.io/github/stars/joexk1/JoeBro-Mobile?style=flat&logo=github&label=stars" alt="GitHub stars"></a>
  <a href="https://github.com/joexk1/JoeBro-Mobile/releases/latest"><img src="https://img.shields.io/github/v/release/joexk1/JoeBro-Mobile?style=flat&label=release" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/platform-iOS-lightgrey?style=flat&logo=apple" alt="Platform: iOS">
  <a href="LICENSE"><img src="https://img.shields.io/github/license/joexk1/JoeBro-Mobile?style=flat&label=license" alt="License: GPLv3"></a>
  <a href="https://github.com/joexk1/JoeBro-Mobile/commits/main"><img src="https://img.shields.io/github/last-commit/joexk1/JoeBro-Mobile/main?style=flat&label=last%20commit" alt="Last commit"></a>
</p>

<p align="center">
  <a href="https://joebro.pages.dev/"><b>joebro.pages.dev</b></a> ·
  <a href="https://github.com/joexk1/JoeBro"><b>Mac app</b></a> ·
  <a href="https://github.com/joexk1/joebro-plugins"><b>Plugins</b></a> ·
  <a href="https://github.com/joexk1/JoeBro-Legacy"><b>Legacy JoeBro</b></a>
</p>

---

JoeBro Mobile 2.0 trims the app down to two tabs: **Personal Agent** and **Agents**. Both talk to the same local backend as your Mac, with local **Live Voice**, smooth scrolling, and full theming.

> Want the older 4-tab workspace version? **[JoeBro Legacy](https://github.com/joexk1/JoeBro-Legacy)** has the final workspace releases for macOS, iOS, and Rust.

![Every theme, in your pocket](README_assets/plates/ios-plate-theming.png)

## What's in it

- **Personal Agent + Live Voice:** Same personal agent as your Mac. Bring your own local models (Ollama, LM Studio, `localinf`) or API keys, and tap the lightning bolt for hands-free Live Voice with the Living ASCII orb.
- **Coding agents:** Watch and message **Claude Code, Codex, OpenCode, and Antigravity** sessions live from your phone. Queue messages, switch permission modes, and approve prompts inline, on the lock screen, or in the Dynamic Island.
- **Shared memory & MCPs:** Your memory and MCP tools stay local on your own machine.
- **Theming:** Custom photo wallpapers, adjustable glass opacity, colour palettes, animated ASCII scenes, and dark/light mode.
- **No account, no cloud:** Source release, so your bundle ID, signing team, and push key stay yours.

---

## What you need

- A Mac (or Linux/Raspberry Pi host) running **JoeBro 2.0**
- An iPhone on iOS 26 (or matching Xcode SDK)
- Xcode and an Apple ID (free is fine to build to your own phone; paid Apple Developer account only if you want push notifications)
- Tailscale (optional, recommended away from home)

---

## Setup

1. Clone this repo.
2. Copy `Config/Local.xcconfig.example` to `Config/Local.xcconfig`.
3. Set `DEVELOPMENT_TEAM` (your 10-character Team ID) and `BUNDLE_ID_PREFIX` (something like `com.yourname.joebro`). The Dynamic Island widget, Share extension, and App Group all derive from it.
4. Open `JoeBroMobile.xcodeproj`, pick your phone, and press Run.

`Local.xcconfig` is gitignored. Never commit it.

---

## Pairing

1. On the Mac, open **Settings > Mobile** and turn on **Let my phone connect**.
2. Open JoeBro Mobile on your iPhone and scan the QR code (or paste the link/token).
3. The token lives only in the iOS Keychain on that phone. Use **Rotate token** on the Mac anytime to revoke access.

---

## License

GPL-3.0. See [LICENSE](LICENSE).
