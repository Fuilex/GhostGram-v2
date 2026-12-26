<p align="center">
  <img src="Ghostgram/Features/Interface/Assets/AppIcons/Ghost.alticon/GhostgramIcon@3x.png" width="112" height="112" alt="GhostGram">
</p>

<h1 align="center">GhostGram v2</h1>

<p align="center">
  Rework by <b>Fuilex</b> (<a href="https://t.me/frayserboy1">@frayserboy1</a>)<br>
  Unofficial Telegram client for iOS based on Telegram 13.5 and Ghostgram
</p>

<p align="center">
  <b>English</b>
  /
  <a href="README.ru.md">Русский</a>
</p>

<p align="center">
  <a href="https://github.com/Fuilex/GhostGram-v2/releases/latest">Download IPA (Releases)</a>
  /
  <a href="GHOSTGRAM_V2.md">Sideload Push Setup</a>
  /
  <a href="https://t.me/frayserboy1">Contact Developer</a>
</p>

All mod settings live in one place: **Settings -> Ghostgram** (works in both classic Settings and Settings v2).

## What is new and reworked in v2

### Sideload notifications (GBox / ESign / Feather)
- **Background Keep-Alive**: native local notifications directly from GhostGram with sender avatars. In the background it keeps only a single lightweight main MTProto socket alive (media workers and background hole/story sync pause) with a low-power silent audio buffer to cut battery drain.
- **No `You have a new message` spam**: when Keep-Alive or Web Push relay is enabled, the app unregisters the broken APNs token on Telegram servers and cleans up undecryptable fallback alerts.
- **Web Push Relay (`token_type = 10`)**: instant pushes through your own free Cloudflare Worker (`push-relay/`) to Bark (App Store), ntfy or a custom Webhook. Works even when the app is completely closed with zero extra battery use.

### Dock bar and music player
- **Dock Mini-Player (Beta)**: morphs the live Telegram tab bar into a compact mini-player on scroll with a spring transition into the playlist.
- **Profile music card**: large track card for both classic profiles and Profile v2 with album artwork, card styles (Telegram, Liquid Glass, blur, gradient), background pattern (paper planes, Premium icons or custom emoji), playback animations and position toggle (above or below action buttons).

### Dynamic Island badge
- Dedicated settings section with live preview.
- Modes: logo + title, logo only, account `@username` or custom text (with or without `@`).
- Adjustable badge size, logo scale, font size, colors, light/dark themes and an exact Dynamic Island fit toggle.
- Hides immediately when entering the App Switcher while staying visible in screenshots and screen recordings.

### Local Premium and fixes
- **Local Premium**: one toggle in profile settings enables the Premium badge on your profile, premium app icons, avatar backgrounds/stickers and video avatars, HD stories, viewing existing folders, clickable bio links and ad hiding on this device. Server-side limits still require a real subscription.
- **Settings v2 support**: the Ghostgram menu row is integrated directly into the new Settings screen right under "My Profile".
- **Bug fixes**: fixed picking and sending files from the Files app, Share Extension handoff and pasting media from the clipboard.

## Core Ghostgram features

- **Privacy**: Ghost Mode (read messages and view stories silently, hide typing and online status, read on action, exceptions by chat or folder), delayed sending, anonymous mode, local phone number and profile spoofing.
- **Messages**: keep deleted messages and edit history with media, copy and screenshot in protected chats, keep self-destructing media, translation and translate before sending, word replacement rules, bookmarks, chat export to HTML and JSON.
- **Security**: passcode or Face ID on specific chats, secret folder, hide chats in screenshots, Face ID on account switch.
- **Media and calls**: voice changer and equalizer, voice and video message transcription (Apple Speech without Premium), AR masks in video messages and calls, call recording, faster downloads.
- **Appearance**: AMOLED theme and keyboard, custom bubbles (including Liquid Glass), custom fonts, animated chat and profile backgrounds, snowfall, icon packs, user ID, DC and registration date in profiles.
- **Built-in VPN**: VLESS subscriptions and servers powered by Xray-core inside the app.

## Installation

1. Open [Releases](https://github.com/Fuilex/GhostGram-v2/releases/latest) and download the latest `GhostGram-v2.ipa`.
2. Sign and install it with GBox, ESign, Feather or another sideloader using your certificate.
3. For notifications, go to **Settings -> Ghostgram -> More -> Sideload Push** or read [GHOSTGRAM_V2.md](GHOSTGRAM_V2.md).

## Building from source

Requires macOS with Xcode and Python 3 (Bazel is downloaded automatically), or use the included GitHub Actions workflow `.github/workflows/build-ghostgram-v2.yml`.

```sh
git clone --recursive -j8 https://github.com/Fuilex/GhostGram-v2.git
cd GhostGram-v2
cp build-system/ghostgram-configuration.example.json build-system/ghostgram-configuration.json
build-system/GGBuildRelease.sh 20008
```

## Links

- Rework developer: [@frayserboy1](https://t.me/frayserboy1) (Fuilex)
- Original Ghostgram channel: [@ghostgrama](https://t.me/ghostgrama)
- Chat: [@ghostgramchat](https://t.me/ghostgramchat)
- Forum: [@ghostgramforum](https://t.me/ghostgramforum)

## License

Distributed under the [GNU GPL v2](LICENSE), like the Telegram iOS source code it is based on. Not affiliated with Telegram.
