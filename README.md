<div align="center">

<img src="Ghostgram/Features/Interface/Assets/AppIcons/Ghost-readme.png" width="116" height="116" alt="GhostGram v2">

<h1>GhostGram v2</h1>

<p>
  rework by <b>Fuilex</b> (<a href="https://t.me/frayserboy1">@frayserboy1</a>)<br>
  unofficial telegram client for ios based on telegram 13.5 and ghostgram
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
    <img src="https://img.shields.io/badge/License-GPL%20v2-30363D?style=for-the-badge" alt="License">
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
  <a href="GHOSTGRAM_V2.md">Sideload Push Guide</a>
  &nbsp;|&nbsp;
  <a href="https://t.me/frayserboy1">Contact me</a>
</p>

</div>

<br>

> [!TIP]
> all mod settings are in **Settings -> Ghostgram** (works in both classic Settings and Settings v2 right under **My Profile**)

## what i added and reworked in v2

<table>
  <tr>
    <td width="50%" valign="top">
      <h3>dock bar mini player</h3>
      <code>Settings -> Ghostgram -> Appearance -> Panels</code>
      <br><br>
      tab bar morphs into a compact liquid glass mini player when scrolling and opens the playlist with a smooth spring animation, you can also pick dock size and playlist animation style right in settings
    </td>
    <td width="50%" valign="top">
      <h3>profile music + nft lighting</h3>
      <code>Settings -> Ghostgram -> Appearance -> Profile & Settings</code>
      <br><br>
      big track card for both classic profile and profile v2 with album cover, styles (telegram, liquid glass, blur, gradient), real time nft gift lighting in profile v2 when using liquid glass, custom emoji patterns and audio reactive animations
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <h3>context menu blur</h3>
      <code>Settings -> Ghostgram -> Appearance -> Panels -> Context Menu</code>
      <br><br>
      slider to adjust background blur behind message context menus from <code>0%</code> (no blur at all) up to <code>150%</code>, with a live preview right on your real chat wallpaper and theme
    </td>
    <td width="50%" valign="top">
      <h3>liquid glass app icons</h3>
      <code>Settings -> Ghostgram -> Appearance -> Icons -> App Icon</code>
      <br><br>
      redesigned icon picker in apple liquid glass style with categories (<code>Ghost</code>, <code>V2</code>, <code>Peek</code>, <code>Telegram</code>), smooth animations and 13 built in ghostgram icons plus all telegram icons
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <h3>sideload push & battery fix</h3>
      <code>Settings -> Ghostgram -> More -> Sideload Push</code>
      <br><br>
      local notifications via lightweight background keep alive (with avatars, auto clear when read, sender/text toggles and no <code>You have a new message</code> spam) or web push relay (<code>token_type = 10</code>) to bark, ntfy or webhook, plus battery and heating optimization
    </td>
    <td width="50%" valign="top">
      <h3>dynamic island badge</h3>
      <code>Settings -> Ghostgram -> Appearance -> Island Badge</code>
      <br><br>
      separate tab with live preview: logo + text, logo only, your <code>@username</code> or custom text, adjustable size, logo scale, font, colors, exact dynamic island fit (on by default) and auto hide in app switcher
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <h3>chat list & bot banner</h3>
      <code>Settings -> Ghostgram -> Appearance -> Chat List</code>
      <br><br>
      turn off the gray background on pinned chats and archive or tweak its intensity from <code>0%</code> to <code>100%</code> live, plus a toggle to hide the top business bot banner in chats
    </td>
    <td width="50%" valign="top">
      <h3>local premium & updates</h3>
      <code>Appearance -> Profile & Settings</code> / <code>More -> About</code>
      <br><br>
      flexible local premium toggles (badge, icons, avatars, hd stories, folders, bio links, no ads, hide news), toggle to hide the red <code>!</code> notification warning and built in github update checker right under version
    </td>
  </tr>
</table>

## where to find everything

| feature | where in settings |
| :--- | :--- |
| dock mini player and playlist animation | `Settings -> Ghostgram -> Appearance -> Panels` |
| context menu blur (`0%` to `150%`) | `Settings -> Ghostgram -> Appearance -> Panels -> Context Menu` |
| profile music card and nft lighting | `Settings -> Ghostgram -> Appearance -> Profile & Settings` |
| flexible local premium | `Settings -> Ghostgram -> Appearance -> Profile & Settings` |
| pinned chats gray tint and intensity | `Settings -> Ghostgram -> Appearance -> Chat List` |
| hide business bot banner in chats | `Settings -> Ghostgram -> Appearance -> Chat List` |
| liquid glass app icon picker | `Settings -> Ghostgram -> Appearance -> Icons -> App Icon` |
| dynamic island badge | `Settings -> Ghostgram -> Appearance -> Island Badge` |
| sideload push and hide `!` warning | `Settings -> Ghostgram -> More -> Sideload Push` |
| auto and manual update checker | `Settings -> Ghostgram -> More -> About` |

<details>
<summary><b>base ghostgram features</b></summary>
<br>

- **privacy** (`Settings -> Ghostgram -> Privacy`): ghost mode (read messages and stories silently, hide typing and online, read on action, exceptions), delayed send, anonymous mode, local phone and profile spoofing
- **messages** (`Settings -> Ghostgram -> Messages`): keep deleted messages and edit history with media, copy and screenshot in protected chats, keep self destructing media, translate before send, text replacement, bookmarks, chat export to html and json
- **security** (`Settings -> Ghostgram -> Security`): passcode or face id on chats, secret folder, hide chats in screenshots, face id on account switch
- **media and calls** (`Settings -> Ghostgram -> Media & Calls`): voice changer and equalizer, voice and video note transcription without premium, ar masks, call recording, faster downloads
- **appearance** (`Settings -> Ghostgram -> Appearance`): amoled theme and keyboard, custom bubbles, custom fonts, animated backgrounds, snowfall, icon packs, user id, dc and registration date in profiles
- **built in vpn** (`Settings -> Ghostgram -> More`): vless subscriptions and servers via xray core
- **fixes**: fixed sending files from files app, share extension and pasting media from clipboard

</details>

## how to install

1. open [Releases](https://github.com/Fuilex/GhostGram-v2/releases/latest) and grab the latest `GhostGram-*.ipa`
2. sign and install it with **GBox**, **ESign**, **Feather** or whatever sideloader you use
3. for notifications go to **Settings -> Ghostgram -> More -> Sideload Push** or check [GHOSTGRAM_V2.md](GHOSTGRAM_V2.md)

<details>
<summary><b>building from source</b></summary>
<br>

needs macos with xcode and python 3 (bazel downloads itself) or just run `.github/workflows/build-ghostgram-v2.yml`

```sh
git clone --recursive -j8 https://github.com/Fuilex/GhostGram-v2.git
cd GhostGram-v2
cp build-system/ghostgram-configuration.example.json build-system/ghostgram-configuration.json
build-system/GGBuildRelease.sh 20018
```

</details>

## links

- rework dev: [@frayserboy1](https://t.me/frayserboy1) (Fuilex)
- original ghostgram channel: [@ghostgrama](https://t.me/ghostgrama)
- chat: [@ghostgramchat](https://t.me/ghostgramchat)
- forum: [@ghostgramforum](https://t.me/ghostgramforum)

## license

[GNU GPL v2](LICENSE), same as telegram ios source code, not affiliated with telegram
