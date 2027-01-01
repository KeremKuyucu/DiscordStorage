<div align="center">

  <img src="assets/logo.png" alt="DiscordStorage Logo" width="120" />

  <h1>DiscordStorage</h1>

  <p>
    <strong>An experimental Windows and Android client that turns Discord server channels into a chunked, virtual-filesystem cloud drive.</strong>
  </p>

  <p>
    <a href="https://github.com/KeremKuyucu/DiscordStorage/releases">
      <img src="https://img.shields.io/badge/version-0.6.4--beta-5865F2?style=for-the-badge" alt="Version 0.6.4-beta" />
    </a>
    <a href="https://github.com/KeremKuyucu/DiscordStorage">
      <img src="https://img.shields.io/badge/platform-Windows%2010%2B%20%7C%20Android%2010%2B-0078D4?style=for-the-badge" alt="Windows 10+ and Android 10+" />
    </a>
    <a href="https://dart.dev">
      <img src="https://img.shields.io/badge/Dart-%5E3.7.2-0175C2?style=for-the-badge&logo=dart&logoColor=white" alt="Dart ^3.7.2" />
    </a>
    <a href="LICENSE">
      <img src="https://img.shields.io/badge/License-GPL--3.0-blue?style=for-the-badge" alt="GPL-3.0 License" />
    </a>
  </p>

  <p>
    <a href="#overview">Overview</a> •
    <a href="#architecture">Architecture</a> •
    <a href="#security--privacy">Security</a> •
    <a href="#web-sharing--deep-linking">Deep Linking</a> •
    <a href="#getting-started">Setup</a> •
    <a href="#building-from-source">Build</a> •
    <a href="#legal-disclaimer--discord-tos">Disclaimer</a>
  </p>

  <br />

  <img src="assets/app_screenshot.png" alt="DiscordStorage Application Screenshot" width="840" />

</div>

---

## Overview

**DiscordStorage** is an open-source Flutter application for Windows and Android. It treats a private channel on your Discord server as an object store, layered under a familiar folder-and-file interface.

Files up to Discord's standard 20 MB upload limit are sent in a single message, with `.bin` added to the name on Discord so that Discord does not strip metadata such as EXIF from images. Larger files are sliced into ~20 MB binary chunks (`20,961,280` bytes), uploaded by your Discord bot to one shared channel, and tracked via manifest files. When you download a file, DiscordStorage resolves fresh CDN attachment URLs through the Discord Bot API, downloads and merges the segments into your `Downloads` folder, and verifies bit-level integrity with a streaming **SHA-256** checksum.

> [!NOTE]
> On Android, keep the app open while a transfer is running: uploads and downloads do not continue in the background yet. If the app is closed during an upload, pick the same file again to continue where it stopped.

### Key Capabilities

| Capability | Details |
| :--- | :--- |
| **Virtual File System** | Hierarchical folders and files with drag-and-drop moves, search across all folders, manual ordering (`Move Up` / `Move Down`), renaming, deletion (optionally removing the file's messages from Discord), and file recovery via *Find missing files*. |
| **Token-Only Setup** | Paste the bot token and the app finds its channels on your server, or creates them in a private category. Settings shows the connected server and lets you switch to another one. |
| **In-App Preview** | Click an image (up to 50 MB) or a text file (up to 10 MB) to view it without saving it to `Downloads`, and move between files with the arrow keys. Previews are cached on your computer (up to 500 MB), so opening one again makes no request to Discord. Clear the cache in Settings. |
| **Resumable ~20 MB Chunking** | Files over the limit are split into `20,961,280`-byte segments via `RandomAccessFile`; if the server only accepts smaller files, the app falls back to `10,475,274` bytes. An interrupted upload resumes from the last recorded part when you pick the same file again, even from another folder: progress is stored in the app's own data under the file's SHA-256 hash. An interrupted download also continues with the missing parts; finished parts wait in the app's cache for up to a week. |
| **Multi-Device Sync** | Use the same bot on several PCs and phones. Folder changes made at the same time, or while offline, are merged instead of overwriting each other. |
| **Streaming SHA-256 Verification** | Computes SHA-256 digests over `file.openRead()` streams before upload and after sequential reassembly (`openWrite()`), preventing full-file RAM buffering on large files. |
| **Encrypted Bot Token** | On Windows the token is encrypted with DPAPI (`CryptProtectData` via `dart:ffi`), bound to your Windows user logon. On Android it is encrypted with an AES-GCM key held in the Android Keystore. Legacy plaintext tokens migrate automatically on startup. |
| **Rate-Limit Aware Bot API** | Uploads and downloads honor HTTP `429` (`retry_after`) and retry transient network or 5xx errors with exponential backoff. |
| **Web Sharing & `discordstorage://`** | Publishes ephemeral share manifests to `discordstorage-share.vercel.app` and launches downloads directly from `discordstorage://<ID>` URIs or CLI arguments. |
| **Transfer Panel** | Uploads, downloads, and shares run in a queue with progress, MB/s speed, and time remaining inside the app. Failed transfers can be retried, and uploads continue where they stopped. Windows toasts (`local_notifier`) announce completion and errors. |
| **Structured Diagnostics** | Thread-safe JSON Lines logger (`%APPDATA%\DiscordStorage\logs\app_logs.jsonl`) with 10 MB log rotation and an in-app viewer featuring live 3s auto-refresh, filtering, search, Notepad launch, and Explorer reveal. |
| **Themes, Localization & Updates** | Light/Dark mode (`theme_mode_builder`), English and Turkish UI (`assets/lang/`), and an automatic GitHub Releases update check on launch. |

---

## Architecture

DiscordStorage separates **virtual directory metadata** from **chunked file payloads** and keeps each in its own channel, both in one category:

- **Backup channel (`discord-storage-main-shard-persistent-data-9b1e`):** Stores serialized `filesystem.txt` snapshots of your folder hierarchy (mirrored locally via `shared_preferences`). Each snapshot's message lists the snapshots it was based on, so changes from devices that wrote at the same time are merged three ways. v0.5.0-beta and earlier overwrite the list without merging, so update every device you use.
- **Upload channel (`discord-storage-uploads`):** Holds every uploaded file. A file within the upload limit is one message with the file attached and its name, size, and SHA-256 hash in the text; the folder hierarchy points to that message. A larger file is a series of part messages followed by one manifest message, whose attachment lists the total parts, filename, SHA-256 hash, channel ID, and per-part `{partNo, channelId, messageId}` mappings; the folder hierarchy points to the manifest message.

> [!WARNING]
> Do not rename or delete these two channels. Deleting the upload channel deletes every file in it.

Files uploaded with v0.5.0-beta or earlier each have their own channel. They stay there and keep working; only new uploads use the shared channel.

```mermaid
flowchart TD
    subgraph Upload ["Upload Pipeline"]
        U1["Source File"] --> U2["Stream SHA-256 Digest"]
        U2 --> U3["Find or Create Upload Channel"]
        U3 --> U9{"Fits in One Message?"}
        U9 -- "Yes" --> U10["Upload File in a Single Message"]
        U10 --> U8
        U9 -- "No" --> U4["Split into 20,961,280-byte Parts"]
        U4 --> U5["Upload Parts Sequentially via Bot API"]
        U5 --> U6["Record Message IDs in Local Progress File"]
        U6 --> U7["Upload Manifest Message"]
        U7 --> U8["Sync Virtual FS Snapshot to Backup Channel"]
    end

    subgraph Download ["Download & Verification Pipeline"]
        D1["Manifest Message or Share ID"] --> D2["Fetch .links.txt Manifest"]
        D2 --> D3["Resolve Fresh CDN URLs via Bot API"]
        D3 --> D4["Sequential Part Download to App Cache"]
        D4 --> D5["Stream Merge into Target File"]
        D5 --> D6["Compute Stream SHA-256"]
        D6 --> D7{"Matches Expected Hash?"}
        D7 -- "Yes" --> D8["Verified File Ready"]
        D7 -- "No" --> D9["Hash Mismatch Alert"]
    end
```

---

## Security & Privacy

- **Windows DPAPI Token Protection (`SecureStorageService`):** Rather than saving your Discord bot token in plaintext configuration files, DiscordStorage invokes `CryptProtectData` and `CryptUnprotectData` from `Crypt32.dll` using `dart:ffi` (with `CRYPTPROTECT_UI_FORBIDDEN`). Encrypted tokens are stored with a `dpapi:` Base64 prefix and can only be decrypted by the same Windows user account on the same machine.
- **Android Keystore Token Protection:** On Android the token is encrypted with an AES-GCM key that stays in the device's Keystore, stored with a `keystore:` prefix, and left out of Android backups.
- **File Payload Scope:** Token encryption protects your **local bot credentials**. File segments uploaded to Discord are stored as standard Discord channel attachments (not client-side encrypted), so keep your storage Discord server private and avoid uploading sensitive files.
- **Preview Cache:** Files you preview are kept unencrypted in `%LOCALAPPDATA%\com.kk\discordstorage\previews` (on Android, in the app's private storage) until you clear them in Settings or they are pushed out by newer ones. Deleting a file from Discord in the app also deletes its cached copy.
- **Startup Telemetry & Update Checks:** On launch, DiscordStorage checks the [GitHub Releases API](https://api.github.com/repos/KeremKuyucu/DiscordStorage/releases) for newer builds and sends a single-per-session `app_opened` event via `TelemetryService` (using the storage channel ID or an anonymous generated identifier). Uncaught errors are reported with their type and stack trace, never their message, since it could contain file names or links. Both reports can be turned off under **Settings → Privacy**.

---

## Web Sharing & Deep Linking

DiscordStorage combines a lightweight manifest proxy with a `discordstorage://` link handler:

### Web Share Portal (`discordstorage-share.vercel.app`)
Choosing **Share** on any file resolves fresh CDN URLs for all parts, packs them with the filename, part count, and SHA-256 hash into `<fileName>.links.txt`, and uploads that manifest to `https://discordstorage-share.vercel.app/api/upload`. No binary file chunks are hosted on the share portal itself—only the manifest metadata.

> [!IMPORTANT]
> Because Discord CDN attachment URLs embedded in share manifests expire periodically, generated web share links are temporary (valid for about 24 hours).

### Custom Protocol (`discordstorage://`)
During Windows startup (`ProtocolService.registerWindowsProtocol`) and installation via Inno Setup, DiscordStorage registers `discordstorage://` under `HKCU\Software\Classes\discordstorage`—**no Administrator privileges required**. On Android the app's manifest declares the link.

You can open shared files in any of four ways:
- **Web Portal:** Open `https://discordstorage-share.vercel.app/<ID>` and start the download in the app. On Android the link opens the app directly.
- **Protocol URI:** `discordstorage://<ID>`
- **Command Line:** `discordstorage.exe <ID>`
- **In-App Download:** Click the top-bar **Download** icon and paste any 17–20 digit ID.

---

## Getting Started

### 1. Install on Windows

1. Download `DiscordStorage_0.6.4-beta_Installer.exe` from [GitHub Releases](https://github.com/KeremKuyucu/DiscordStorage/releases).
2. Run the installer (per-user install, no elevation needed). It installs into `%APPDATA%\DiscordStorage`, optionally creates Desktop/Quick Launch shortcuts, and registers the `discordstorage://` protocol handler.

> [!NOTE]
> Windows may show **Windows protected your PC**, because the installer is signed with the author's own certificate, which Windows does not know. If you downloaded it from the releases page above, click **More info**, then **Run anyway**.

### Install on Android

Download the `universal` APK from [GitHub Releases](https://github.com/KeremKuyucu/DiscordStorage/releases) and open it (Android 10 or newer). The `arm64-v8a` APK is smaller and fits most current phones. Downloaded files are saved to the `Download` folder; no storage permission is needed.

### 2. Configure a Discord Bot & Private Server

1. Open the [Discord Developer Portal](https://discord.com/developers/applications) and create a **New Application**.
2. Go to the **Bot** tab:
   - Only if you have files uploaded with v0.5.0-beta or earlier: enable **Message Content Intent** under *Privileged Gateway Intents*. Those files were posted by webhooks, and the bot cannot read them without it.
   - Generate/reset and copy your **Bot Token**.
3. Launch **DiscordStorage**, paste the token in **Settings**, and click **Connect**.
   - If the bot is not in a server yet, the app shows an invite link with the permissions it needs (`Manage Channels`, `View Channels`, `Send Messages`, `Attach Files`, `Read Message History`). Add the bot to a **private** server you control and click **Connect** again.
   - The app looks for its two channels by name on all of the bot's servers. If it finds them in one place, it connects there. If there are none, it creates a `DiscordStorage` category visible only to the bot (and server administrators) with both channels in it.
   - If several servers or categories are possible, it asks which one to use and shows each one's category and last backup time. You can switch later with **Change** in Settings; each server keeps its own file list.
   - On another computer, the same token finds the same files.
4. If files are missing from the list, click **Find** next to *Find missing files* in Settings.

---

## Building from Source

### Prerequisites

- **OS:** Windows 10 or Windows 11 (64-bit)
- **Toolchain:** [Flutter SDK](https://docs.flutter.dev/get-started/install/windows) (`stable` channel, Dart SDK `^3.7.2`)
- **Compiler:** [Visual Studio 2022](https://visualstudio.microsoft.com/) with the **Desktop development with C++** workload
- **Optional (Installer):** [Inno Setup 6](https://jrsoftware.org/isdl.php) (`ISCC.exe`)

### Commands

```powershell
# Clone repository
git clone https://github.com/KeremKuyucu/DiscordStorage.git
cd DiscordStorage

# Install Dart/Flutter dependencies
flutter pub get

# Run unit tests
flutter test

# Run in debug mode
flutter run -d windows

# Build Windows release executable
flutter build windows --release

# Build Android APK (signed with the debug key unless android/key.properties exists)
flutter build apk --release
```

The release build outputs to `build\windows\x64\runner\Release\discordstorage.exe`.

To package the Windows installer locally with Inno Setup 6:

```powershell
& "C:\Program Files (x86)\Inno Setup 6\ISCC.exe" `
  "/DProjectRoot=$PWD" `
  "/DOutputDir=$PWD\installers" `
  "/DAppVersion=0.6.4-beta" `
  ".github\InnoSetup.iss"
```

### Automated CI/CD Pipeline

Pushing a version tag (`v*`) or triggering a manual workflow dispatch runs [`.github/workflows/release.yml`](.github/workflows/release.yml), which builds the Windows release binary, compiles the Inno Setup installer, optionally Authenticode-signs it with `signtool.exe`, builds signed Android APKs, generates release notes if missing, and publishes the installer and APKs to GitHub Releases.

The Android job needs four repository secrets: `ANDROID_KEYSTORE_BASE64` (the `.jks` file as Base64), `ANDROID_KEY_STORE_PASSWORD`, `ANDROID_KEY_ALIAS`, and `ANDROID_KEY_PASSWORD`.

---

## Diagnostics & Logging

Logs are written asynchronously as structured JSON Lines to:

```text
%APPDATA%\DiscordStorage\logs\app_logs.jsonl
```

When `app_logs.jsonl` exceeds 10 MB, it automatically rotates to `app_logs.jsonl.backup`. You can inspect logs directly inside the app on the **Logs** page, which provides:

- Live auto-refresh stream (every 3 seconds)
- Compact terminal view and expanded card view
- Severity filtering (`ERROR`, `WARNING`, `INFO`, `DEBUG`) and text/caller search
- Clipboard copy and direct actions to open `app_logs.jsonl` in **Notepad** or reveal the folder in **Windows File Explorer**

---

## Legal Disclaimer & Discord ToS

> [!CAUTION]
> **Educational & Experimental Use Only**
>
> - Discord is a real-time chat, voice, and community platform—**not** a cloud file storage service or CDN.
> - Uploading large volumes of data, running automated mass transfers, or saturating API endpoints may trigger Discord's anti-abuse protections and result in **rate-limiting, bot token invalidation/revocation, or account and server suspension**.
> - **Do not** use DiscordStorage to store critical, confidential, or irreplaceable files.
> - The author accepts **no responsibility or liability** for data loss, Discord account or server sanctions, or any violation of [Discord's Terms of Service](https://discord.com/terms). Use this software entirely at your own risk.

---

## Contributing

Contributions, bug reports, and pull requests are welcome:

1. **Fork** the repository.
2. Create a feature branch (`git checkout -b feature/my-change`).
3. Commit your changes (`git commit -m "feat: describe change"`).
4. Push to your branch (`git push origin feature/my-change`) and open a **Pull Request**.

---

## License & Author

- **License:** Distributed under the **GNU General Public License v3.0 (GPL-3.0)**. See [`LICENSE`](LICENSE) for full terms.
- **Author:** [Kerem Kuyucu](https://github.com/KeremKuyucu)
