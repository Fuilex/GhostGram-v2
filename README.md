<p align="center">
  <img src="Ghostgram/Features/Interface/Assets/AppIcons/Ghostgram-v2-banner.png" width="760" alt="Ghostgram v2">
</p>

<div align="center">
<p>
  Rework by <b>Fuilex</b> (<a href="https://t.me/frayserboy1">@frayserboy1</a>)<br>
  Unofficial Telegram client for iOS based on Telegram 13.5 and Ghostgram
</p>

<p>
  <a href="https://github.com/Fuilex/GhostGram-v2/releases/latest">
    <img src="https://img.shields.io/github/v/release/Fuilex/GhostGram-v2?style=for-the-badge&logo=apple&logoColor=white&label=Release&color=111318" alt="Latest Release">
  </a>
  <a href="https://github.com/Fuilex/GhostGram-v2/releases">
    <img src="https://img.shields.io/github/downloads/Fuilex/GhostGram-v2/total?style=for-the-badge&label=Downloads&color=2AABEE" alt="Downloads">
  </a>
  <a href="https://t.me/frayserboy1">
    <img src="https://img.shields.io/badge/Telegram-@frayserboy1-26A5E4?style=for-the-badge&logo=telegram&logoColor=white" alt="Developer">
  </a>
  <a href="LICENSE">
    <img src="https://img.shields.io/badge/License-GPL%20v2-30363D?style=for-the-badge&label=License" alt="License">
  </a>
</p>

<p>
  <b>English</b>
  &nbsp;|&nbsp;
  <a href="README.ru.md">Русский</a>
</p>

<p>
  <a href="https://github.com/Fuilex/GhostGram-v2/releases/latest"><b>Download IPA</b></a>
  &nbsp;|&nbsp;
  <a href="#how-to-set-up-notifications-web-push">Set up Notifications</a>
  &nbsp;|&nbsp;
  <a href="https://t.me/frayserboy1">Contact me</a>
</p>

</div>

<br>

> [!TIP]
> All mod settings are in **Settings -> Ghostgram** (works in both classic Settings and Settings v2 right under **My Profile**)

## What's new in v2

<table>
  <tr>
    <td width="50%" valign="top">
      <h3>Self-Hosted Web Push Notifications (PWA)</h3>
      <code>Settings -> Ghostgram -> More -> Sideload Push</code>
      <br><br>
      Built-in iOS Web Push notification system with no Bark or third-party apps needed, runs 24/7 in the cloud (no PC required), 1-tap Safari pairing, instant high-urgency delivery (<code>Urgency: high</code>), per-chat grouping, notification icon picker right on the page, foreground suppression while you are inside the app and encrypted relay storage. Local Keep-Alive mode with the Notification Avatar Studio is also included
    </td>
    <td width="50%" valign="top">
      <h3>Dynamic Island Video Circle Animation (120Hz)</h3>
      <code>Settings -> Ghostgram -> Media & Calls -> Round Videos</code>
      <br><br>
      Enabled by default: starting a round video springs the camera circle smoothly out of the Dynamic Island at 120Hz with a fluid metaball release. The AR masks button is redesigned in Liquid Glass next to the camera controls, and the recording backdrop blur shares the unified blur intensity slider
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <h3>Customizable iOS Progressive Edge Blur</h3>
      <code>Settings -> Ghostgram -> Appearance -> Chat List</code>
      <br><br>
      Replaces the dark gradient scrim with a smooth native iOS progressive edge blur with full strength, height and transition fade controls. Works across Chat List top and bottom, inside chats top and bottom, and across Settings screens
    </td>
    <td width="50%" valign="top">
      <h3>Dock Bar, Mini-Player & Apple Music Playlist</h3>
      <code>Settings -> Ghostgram -> Appearance -> Panels</code>
      <br><br>
      Tab bar morphs into a Liquid Glass mini-player and opens an Apple Music style playlist on pure OLED black with 120Hz spring morph, floating mini-controls pill, custom accent color, search and offline downloads. Plus smooth dock bar auto-hide while scrolling down and an option to force your profile avatar instead of the Settings icon even with one account
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <h3>Full Local Premium Personalization</h3>
      <code>Settings -> Ghostgram -> Appearance -> Profile & Settings</code>
      <br><br>
      Local Premium saves and shows your custom emoji status (including timed statuses), message and reply colors, reply and profile background emoji patterns, colored folder tags and per-chat wallpapers locally across syncs and restarts, plus flexible toggles (badge, icons, avatars, HD stories, folders, bio links, no ads, hide News) and a one-tap reset button
    </td>
    <td width="50%" valign="top">
      <h3>Profile Music + NFT Lighting</h3>
      <code>Settings -> Ghostgram -> Appearance -> Profile & Settings</code>
      <br><br>
      Big track card for classic profiles and Profile v2 with album cover, styles (Telegram, Liquid Glass, blur, gradient), real-time NFT gift lighting in Profile v2 when using Liquid Glass, custom emoji patterns and audio-reactive animations
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <h3>Context Menu Blur & Liquid Glass Icons</h3>
      <code>Appearance -> Chat List</code> / <code>Appearance -> Icons</code>
      <br><br>
      Adjust real background blur behind message context menus and round video recording from <code>0%</code> to <code>150%</code> with a live preview on your own chat wallpaper, plus a redesigned Apple Liquid Glass app icon picker (<code>Ghost</code>, <code>V2</code>, <code>Peek</code>, <code>Telegram</code>) with 13 built-in Ghostgram icons
    </td>
    <td width="50%" valign="top">
      <h3>Island Badge, Chat List & Sideload Fixes</h3>
      <code>Appearance -> Island Badge</code> / <code>More -> About</code>
      <br><br>
      Dynamic Island badge with live preview and App Switcher auto-hide, pinned chats gray tint toggle and intensity, hide business bot banner in chats, GitHub update checker under Version. Fixed sideload account login timeouts, online dot pixelation, multi-account limit and stuck <code>@</code> mentions in Ghost Mode
    </td>
  </tr>
</table>

## How to set up notifications (Web Push)

Works on iOS 16.4+ even when GhostGram is completely closed, no PC needed and no third-party apps like Bark

1. Go to **Settings -> Ghostgram -> More -> Sideload Push**
2. Turn on **Web Push Relay** and tap **Connect GhostGram Push (Safari)**
3. In Safari tap the **Share** button and choose **Add to Home Screen** -> **Add**
4. Open the **GhostGram** icon from your Home Screen, pick your preferred notification icon if you want and tap **Enable Notifications** -> allow notifications -> tap **Connect to GhostGram**
5. You will be redirected back to GhostGram and paired automatically. You can tap **Send Test Push** right in Sideload Push settings to verify

> [!NOTE]
> If you prefer notifications without Safari or a Home Screen web app, you can use **Local Notifications (Keep-Alive)** with the Notification Avatar Studio in the same **Sideload Push** menu. To host your own private Cloudflare relay instead of the public one, see [GHOSTGRAM_V2.md](GHOSTGRAM_V2.md)

## Where to find everything

| Feature | Where in Settings |
| :--- | :--- |
| Web Push (PWA), Local Keep-Alive, avatar studio and hide `!` warning | `Settings -> Ghostgram -> More -> Sideload Push` |
| Dynamic Island video circle animation (120Hz) | `Settings -> Ghostgram -> Media & Calls -> Round Videos` |
| Customizable iOS progressive edge blur (Chat List, chats, Settings) | `Settings -> Ghostgram -> Appearance -> Chat List` |
| Context menu and round video backdrop blur (`0%` to `150%`) | `Settings -> Ghostgram -> Appearance -> Chat List` |
| Pinned chats gray tint and hide business bot banner | `Settings -> Ghostgram -> Appearance -> Chat List` |
| Dock mini-player, Apple Music playlist, dock auto-hide and avatar tab | `Settings -> Ghostgram -> Appearance -> Panels` |
| Profile music card, NFT lighting and Local Premium | `Settings -> Ghostgram -> Appearance -> Profile & Settings` |
| Liquid Glass app icon picker | `Settings -> Ghostgram -> Appearance -> Icons -> App Icon` |
| Dynamic Island badge | `Settings -> Ghostgram -> Appearance -> Island Badge` |
| Auto and manual update checker | `Settings -> Ghostgram -> More -> About` |

<details>
<summary><b>Base Ghostgram features</b></summary>
<br>

- **Privacy** (`Settings -> Ghostgram -> Privacy`): Ghost Mode (read messages and stories silently, hide typing and online, read on action, exceptions, fixed unread `@` mentions), delayed send, anonymous mode, local phone and profile spoofing
- **Messages** (`Settings -> Ghostgram -> Messages`): keep deleted messages and edit history with media, copy and screenshot in protected chats, keep self-destructing media, translate before send, text replacement, bookmarks, chat export to HTML and JSON
- **Security** (`Settings -> Ghostgram -> Security`): passcode or Face ID on chats, secret folder, hide chats in screenshots, Face ID on account switch
- **Media and calls** (`Settings -> Ghostgram -> Media & Calls`): voice changer and equalizer, voice and video note transcription without Premium, AR masks, call recording, faster downloads
- **Appearance** (`Settings -> Ghostgram -> Appearance`): AMOLED theme and keyboard, custom bubbles, custom fonts, animated backgrounds, snowfall, icon packs, user ID, DC and registration date in profiles
- **Built-in VPN** (`Settings -> Ghostgram -> More`): VLESS subscriptions and servers via Xray-core
- **Fixes**: fixed sideload account login timeouts (APNs and reCAPTCHA), multi-account limit, sending files from Files app, Share Extension and pasting media from clipboard

</details>

## Installation

1. Open [Releases](https://github.com/Fuilex/GhostGram-v2/releases/latest) and download the latest `GhostGram-*.ipa`
2. Sign and install it with **GBox**, **ESign**, **Feather** or whatever sideloader you use
3. Set up push notifications using the [How to set up notifications](#how-to-set-up-notifications-web-push) section above

<details>
<summary><b>Building from source</b></summary>
<br>

Needs macOS with Xcode and Python 3 (Bazel downloads itself) or just run `.github/workflows/build-ghostgram-v2.yml`

```sh
git clone --recursive -j8 https://github.com/Fuilex/GhostGram-v2.git
cd GhostGram-v2
cp build-system/ghostgram-configuration.example.json build-system/ghostgram-configuration.json
build-system/GGBuildRelease.sh 20026
```

</details>

## Links

- Rework dev: [@frayserboy1](https://t.me/frayserboy1) (Fuilex)
- Original Ghostgram channel: [@ghostgrama](https://t.me/ghostgrama)
- Chat: [@ghostgramchat](https://t.me/ghostgramchat)
- Forum: [@ghostgramforum](https://t.me/ghostgramforum)

## License

[GNU GPL v2](LICENSE), same as Telegram iOS source code, not affiliated with Telegram
