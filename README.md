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

### Dock bar and mini-player
**Where:** `Settings -> Ghostgram -> Appearance -> Panels`
- **Dock Mini-Player**: live morphing of the native Telegram tab bar into a compact Liquid Glass mini-player on scroll, with a live interactive preview right in settings.
- **Spring playlist transition**: smooth spring open/close morph directly between the mini-player pill and the playlist, with options to choose spring or standard Telegram animation and playlist size.
- **Standard dock size**: keeps the tab bar proportions consistent and clean by default, with an option to unlock custom sizing.

### Profile music card and Profile v2 NFT lighting
**Where:** `Settings -> Ghostgram -> Appearance -> Profile & Settings`
- **Large profile track card**: works in both classic profiles and Profile v2 with album artwork and live preview in settings.
- **Card styles**: Telegram, Liquid Glass (reacts to real-time NFT gift illumination in Profile v2), blur, and custom two-color gradient, plus adjustable corner radius and position (above or below action buttons).
- **Patterns and sound-reactive animations**: paper planes, Telegram Premium profile icons, or custom gift/emoji symbols, plus audio-reactive playback animations.

### Context menu backdrop blur
**Where:** `Settings -> Ghostgram -> Appearance -> Panels -> Context Menu`
- **Menu Background Blur (`0%` to `150%`)**: controls the real Gaussian blur radius behind message context menus (from completely sharp `0%` to extra deep `150%`, with `100%` matching Telegram default).
- **Real chat preview**: updates live on top of your actual Telegram chat wallpaper, theme, real message bubbles, and Liquid Glass context menu.

### Chat list tweaks
**Where:** `Settings -> Ghostgram -> Appearance -> Chat List`
- **Pinned chats background**: toggle to completely remove the gray tint on pinned chats and Archive, or fine-tune its intensity (`0%` to `100%`) live with instant preview.
- **Bot banner in chats**: toggle to show or hide the top "bot manages this chat" business bot banner inside chats.

### Apple Liquid Glass app icon studio
**Where:** `Settings -> Ghostgram -> Appearance -> Icons -> App Icon`
- **Liquid Glass redesign**: hero preview card, animated segmented category bar (`Ghost`, `V2`, `Peek`, `Telegram`), and spring selection animations.
- **13 built-in Ghostgram icons**: `Dark`, `Light`, `Midnight`, `Titanium`, `Blue`, `Dark V2`, `Light V2`, `Midnight V2`, `Titanium V2`, `Blue V2`, `GG Peek`, `Peek`, `Peek V2`, plus all built-in Telegram icons.

### Dynamic Island badge
**Where:** `Settings -> Ghostgram -> Appearance -> Island Badge`
- Dedicated section with live preview.
- Modes: logo + title, logo only, account `@username`, or custom text (with or without `@`).
- Adjustable badge scale, logo scale, font size, colors, light/dark themes, and exact Dynamic Island fit (enabled by default).
- Automatically hides when entering the App Switcher while staying visible in screenshots and screen recordings.

### Sideload notifications and battery optimization
**Where:** `Settings -> Ghostgram -> More -> Sideload Push`
- **Background Keep-Alive**: native local notifications directly from GhostGram with sender avatars, auto-clear when messages are read, sender name and message text toggles, sound toggle, and muted/group/channel filters.
- **No `You have a new message` spam**: automatically unregisters the broken sideload APNs token on Telegram servers and cleans up undecryptable fallback alerts.
- **Hide notifications warning**: toggle to remove Telegram's red `!` badge from the Settings tab and the "Notifications and Sounds" row when system notifications are disabled.
- **Web Push Relay (`token_type = 10`)**: instant pushes through your own free Cloudflare Worker (`push-relay/`) to Bark (App Store), ntfy, or a custom Webhook. Works even when the app is completely closed.
- **Battery and heating optimization**: optimized foreground and background activity so the phone stays cool while keeping notifications fast and reliable.

### Flexible Local Premium
**Where:** `Settings -> Ghostgram -> Appearance -> Profile & Settings`
- Granular toggles for the Premium profile badge, premium app icons, avatar backgrounds/stickers/videos, HD stories, folders, clickable bio links, ad hiding, and hiding the News feed. Server-side limits still require a real subscription.

### Built-in update checker and fixes
**Where:** `Settings -> Ghostgram -> More -> About`
- **Check for Updates**: manual GitHub Releases check right under Version with release notes popup and direct download link.
- **Auto-Check Updates**: lightweight background check at most once every 24 hours.
- **Native Telegram DEV badge**: clean native Telegram admin-style badge always visible on developer accounts.
- **Settings v2 and bug fixes**: native Ghostgram entry in Settings v2 right under "My Profile", plus fixes for picking/sending files from the Files app, Share Extension handoff, and pasting media from the clipboard.

## Core Ghostgram features

- **Privacy** (`Settings -> Ghostgram -> Privacy`): Ghost Mode (read messages and view stories silently, hide typing and online status, read on action, exceptions by chat or folder), delayed sending, anonymous mode, local phone number and profile spoofing.
- **Messages** (`Settings -> Ghostgram -> Messages`): keep deleted messages and edit history with media, copy and screenshot in protected chats, keep self-destructing media, translation and translate before sending, word replacement rules, bookmarks, chat export to HTML and JSON.
- **Security** (`Settings -> Ghostgram -> Security`): passcode or Face ID on specific chats, secret folder, hide chats in screenshots, Face ID on account switch.
- **Media and calls** (`Settings -> Ghostgram -> Media & Calls`): voice changer and equalizer, voice and video message transcription (Apple Speech without Premium), AR masks in video messages and calls, call recording, faster downloads.
- **Appearance** (`Settings -> Ghostgram -> Appearance`): AMOLED theme and keyboard, custom bubbles (including Liquid Glass), custom fonts, animated chat and profile backgrounds, snowfall, icon packs, user ID, DC and registration date in profiles.
- **Built-in VPN** (`Settings -> Ghostgram -> More`): VLESS subscriptions and servers powered by Xray-core inside the app.

## Installation

1. Open [Releases](https://github.com/Fuilex/GhostGram-v2/releases/latest) and download the latest `GhostGram-*.ipa`.
2. Sign and install it with GBox, ESign, Feather, or another sideloader using your certificate.
3. For notifications, go to **Settings -> Ghostgram -> More -> Sideload Push** or read [GHOSTGRAM_V2.md](GHOSTGRAM_V2.md).

## Building from source

Requires macOS with Xcode and Python 3 (Bazel is downloaded automatically), or use the included GitHub Actions workflow `.github/workflows/build-ghostgram-v2.yml`.

```sh
git clone --recursive -j8 https://github.com/Fuilex/GhostGram-v2.git
cd GhostGram-v2
cp build-system/ghostgram-configuration.example.json build-system/ghostgram-configuration.json
build-system/GGBuildRelease.sh 20018
```

## Links

- Rework developer: [@frayserboy1](https://t.me/frayserboy1) (Fuilex)
- Original Ghostgram channel: [@ghostgrama](https://t.me/ghostgrama)
- Chat: [@ghostgramchat](https://t.me/ghostgramchat)
- Forum: [@ghostgramforum](https://t.me/ghostgramforum)

## License

Distributed under the [GNU GPL v2](LICENSE), like the Telegram iOS source code it is based on. Not affiliated with Telegram.
