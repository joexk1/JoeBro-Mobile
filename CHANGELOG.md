# Changelog

## 1.8.0 — 2026-12-06

### Added

- **Redesigned Coding Agent launcher & resume flow.** Unified New / Resume sheet with host and harness pickers, model selection, permission modes, optional git worktrees, remote folder browser, and one-tap session handoff.
- **Live terminal screen & session controls.** View live PTY terminal output, send quick control keys (`Esc`, `Ctrl+C`, `Tab`, arrows, `Enter`), and cleanly end coding agent sessions directly from the Agents tab.

### Fixed & Improved

- Cached ISO8601 date formatters for smoother scrolling and lower CPU overhead in chat and agent lists.
- Improved agent stop/cancel handling and Live Activity updates for active coding sessions.

## 1.7.0 — 2026-12-01

### Fixed & Improved

- Increased network timeouts and hardened retry handling for long-running agent and tool requests.
- Reduced background polling overhead in the Agents tab and chat views.
- Improved Apple Reminders sync reliability and error handling.

## 1.6.0 — 2026-11-22

- Refreshed the chats, agents, workspace, and settings screens with the new JoeBro appearance.
- Start or resume Claude Code, Codex, and OpenCode sessions and follow them in Chats.
- Answer coding-agent questions and permission prompts inline. Supported Live Activities can open questions in the app and handle yes/no approvals.
- Improved scrolling across tabs and stopped background refresh timeouts from interrupting the foreground UI.

## 1.5.0 — 2026-11-12

### Added

- **Night Shift.** Add, reorder, cancel and run tasks from the phone. Morning review cards show the diff, test result and summary, with Approve, Reject and Follow-up on the lock screen. It never pushes.
- **Shared Memory.** One Memory screen for you, your projects and global facts, with search, strength, provenance, pin, edit, archive and history. Needs JoeBro 1.5 on your Mac.
- **Live agents and subagents** in the Agents tab and the Dynamic Island, nested under their parent. New runs start on the Island through push-to-start, even with the app in the background.
- **Resume.** Recent coding sessions have a Resume button, and the phone agent can pick up a session by asking.
- **Morning briefing and proactive autonomy** are in the shipped app.
- **Demo mode** (-JoeBroDemo in debug builds, "Try the demo" at pairing) for trying the app without a Mac.
- **Header scenes.** Pick one of 34 animated ASCII scenes under Settings > Appearance and it plays behind the JoeBro tab's header. It pauses under Reduce Motion, when the app is inactive and when the header is off screen. A photo wallpaper turns it off. The Live Activity on the lock screen shows a still of the same scene. The scenes are from [bas3line/ascii](https://github.com/bas3line/ascii) (MIT).
- **Black & White theme.** A new wallpaper swatch that follows the iPhone's light or dark setting: black in dark mode, white in light mode. The other wallpapers stay dark.
- A reply that ran several tools shows one **steps** row with a plain-language summary. Expand it to see each call.
- Search in the Tools list.

### Changed

- The app no longer forces dark mode in its Info.plist. It picks dark for every wallpaper except Black & White.
- A GET that fails because the connection dropped is retried once.
- Pulling to refresh in the Agents tab replaces a poll that is still running instead of waiting for it.

## 1.4.0 - 2026-11-03

Needs JoeBro 1.4.0 or later on your Mac.

### Added

- **Coding agents** linked with [joebro-plugins](https://github.com/joexk1/joebro-plugins) (Claude Code, Codex, opencode) appear in the Agents tab and the Dynamic Island, counted once.
- **Approve or Deny from the lock screen** when one of them is waiting on a permission prompt. Approving needs Face ID; denying never does. Works when the agent runs in kitty or tmux.
- **Proactive mode** in Settings: off, read only or full. You can see what JoeBro spotted or did in the background and undo it.
- **Shopping list** in the Workspace hub.
- **Apple Health.** Read-only HealthKit access to daily totals (steps, sleep, heart rate, workouts), sent only to your own JoeBro for a weekly recap. Off until you allow it.

## 1.3.0 - 2026-10-13

First public release. Needs JoeBro 1.3.0 or later on your Mac.

### Added

- Pairing with your Mac by QR code, link, or pasting the URL and token. The app checks both before saving anything.
- The phone agent: one persistent chat that follows your default model and delegates work to chats bound to folders.
- Chats, agents, documents, email, calendar, research and workspace tabs, all served by your own Mac.
- Inbox for notices from the agent, tasks and agents.
- Optional push notifications and Live Activities, using your own Apple key.
- Optional location for weather.
- Share extension, voice input and a Face ID lock.
- No MCP servers are connected by default.

### Security

- The token is stored in the Keychain, on that phone only.
- The phone can't add MCP servers or plugins on the Mac.
