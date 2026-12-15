<div align="center">

  <img src="assets/logo.png" alt="DiscordStorage Logo" width="120" />

  <h1>DiscordStorage</h1>

  <p>
    <strong>An experimental Windows desktop client that turns Discord server channels into a chunked, virtual-filesystem cloud drive.</strong>
  </p>

  <p>
    <a href="https://github.com/KeremKuyucu/DiscordStorage/releases">
      <img src="https://img.shields.io/badge/version-0.5.0--beta-5865F2?style=for-the-badge" alt="Version 0.5.0-beta" />
    </a>
    <a href="https://github.com/KeremKuyucu/DiscordStorage">
      <img src="https://img.shields.io/badge/platform-Windows%2010%20%2F%2011%20(x64)-0078D4?style=for-the-badge&logo=windows&logoColor=white" alt="Windows 10 / 11 x64" />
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

**DiscordStorage** is an open-source Flutter desktop application built for Windows. It treats text channels inside a designated Discord server category as a distributed object store, layered under a familiar folder-and-file interface.

Files larger than Discord's standard upload ceiling are sliced into ~10 MB binary chunks (`10,475,274` bytes), transmitted through per-channel Discord webhooks, and tracked via manifest files. When you download a file, DiscordStorage resolves fresh CDN attachment URLs through the Discord Bot API, downloads and merges the segments into your `Downloads` folder, and verifies bit-level integrity with a streaming **SHA-256** checksum.

> [!NOTE]
> As of **v0.5.0-beta**, DiscordStorage focuses exclusively on **Windows desktop** (`windows-latest` builds). Native Windows integrations—such as DPAPI token encryption via Dart FFI, user-scope `discordstorage://` protocol registration, silent toast notifications, and Notepad/Explorer log tools—are built directly around Windows.

### Key Capabilities

| Capability | Details |
| :--- | :--- |
| **Virtual File System** | Hierarchical folders and files with drag-and-drop moves, manual ordering (`Move Up` / `Move Down`), renaming (synced to Discord channel names), deletion (optional remote channel removal), and channel recovery via *Load files from Discord*. |
| **Resumable ~10 MB Chunking** | Splits files into `10,475,274`-byte segments via `RandomAccessFile`. Interrupted uploads can resume from the last recorded part if the local `_links.txt` manifest hash matches. |
| **Streaming SHA-256 Verification** | Computes SHA-256 digests over `file.openRead()` streams before upload and after sequential reassembly (`openWrite()`), preventing full-file RAM buffering on large files. |
| **Windows DPAPI Credential Vault** | Encrypts your Discord bot token using native `CryptProtectData` (`Crypt32.dll`) via `dart:ffi`, bound to your Windows user logon. Legacy plaintext tokens migrate automatically on startup. |
| **Rate-Limit Aware Bot API** | Resolves fresh attachment URLs with HTTP `429` (`retry_after`) awareness and exponential backoff retries for transient network or 5xx errors. |
| **Web Sharing & `discordstorage://`** | Publishes ephemeral share manifests to `discordstorage-share.vercel.app` and launches downloads directly from `discordstorage://<ID>` URIs or CLI arguments. |
| **Throttled Native Notifications** | Uses `local_notifier` for Windows toasts with silent progress throttling (`>= 3s` or `>= 15%` delta), MB/s transfer speed, ETA tracking, and completion/error alerts. |
| **Structured Diagnostics** | Thread-safe JSON Lines logger (`%APPDATA%\DiscordStorage\logs\app_logs.jsonl`) with 10 MB log rotation and an in-app viewer featuring live 3s auto-refresh, filtering, search, Notepad launch, and Explorer reveal. |
| **Themes, Localization & Updates** | Light/Dark mode (`theme_mode_builder`), English and Turkish UI (`assets/lang/`), and an automatic GitHub Releases update check on launch. |

---

## Architecture

DiscordStorage separates **virtual directory metadata** from **chunked file payloads**, storing both inside the Discord category you configure:

- **Metadata Shard (`discord-storage-main-shard-persistent-data-9b1e`):** Automatically created in your storage category to store serialized `filesystem.txt` snapshots of your folder hierarchy (mirrored locally via `shared_preferences`).
- **Per-File Storage Channels:** Each uploaded file creates a dedicated channel inside the category with a `"File Uploader"` webhook. The channel holds all binary part attachments, a `.links.txt` manifest (total parts, filename, SHA-256 hash, webhook URL, and per-part `{partNo, channelId, messageId}` mappings), and a final JSON pointer message.

```mermaid
flowchart TD
    subgraph Upload ["Upload Pipeline"]
        U1["Source File"] --> U2["Stream SHA-256 Digest"]
        U2 --> U3["Create File Channel & Webhook"]
        U3 --> U4["Split into 10,475,274-byte Parts"]
        U4 --> U5["Upload Parts Sequentially via Webhook"]
        U5 --> U6["Record Message IDs in _links.txt"]
        U6 --> U7["Upload Manifest & Pointer JSON"]
        U7 --> U8["Sync Virtual FS Snapshot to Persistent Shard"]
    end

    subgraph Download ["Download & Verification Pipeline"]
        D1["Channel Index or Share ID"] --> D2["Fetch .links.txt Manifest"]
        D2 --> D3["Resolve Fresh CDN URLs via Bot API"]
        D3 --> D4["Sequential Part Download to Downloads"]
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
- **File Payload Scope:** DPAPI protects your **local bot credentials**. File segments uploaded to Discord are stored as standard Discord channel attachments (not client-side encrypted), so keep your storage Discord server private and avoid uploading sensitive files.
- **Startup Telemetry & Update Checks:** On launch, DiscordStorage checks the [GitHub Releases API](https://api.github.com/repos/KeremKuyucu/DiscordStorage/releases) for newer builds and sends a single-per-session `app_opened` event via `TelemetryService` (using the storage channel ID or an anonymous generated identifier).

---

## Web Sharing & Deep Linking

DiscordStorage combines a lightweight manifest proxy with a user-scope Windows URL protocol handler:

### Web Share Portal (`discordstorage-share.vercel.app`)
Choosing **Share** on any file resolves fresh CDN URLs for all parts, packs them with the filename, part count, and SHA-256 hash into `<fileName>.links.txt`, and uploads that manifest to `https://discordstorage-share.vercel.app/api/upload`. No binary file chunks are hosted on the share portal itself—only the manifest metadata.

> [!IMPORTANT]
> Because Discord CDN attachment URLs embedded in share manifests expire periodically, generated web share links are temporary (typically valid for a few days).

### Custom Protocol (`discordstorage://`)
During Windows startup (`ProtocolService.registerWindowsProtocol`) and installation via Inno Setup, DiscordStorage registers `discordstorage://` under `HKCU\Software\Classes\discordstorage`—**no Administrator privileges required**.

You can open shared files in any of four ways:
- **Web Portal:** Open `https://discordstorage-share.vercel.app/<ID>` and launch the desktop prompt.
- **Protocol URI:** `discordstorage://<ID>`
- **Command Line:** `discordstorage.exe <ID>`
- **In-App Download:** Click the top-bar **Download** icon and paste any 17–20 digit ID.

---

## Getting Started

### 1. Install on Windows

1. Download `DiscordStorage_0.5.0-beta_Installer.exe` from [GitHub Releases](https://github.com/KeremKuyucu/DiscordStorage/releases).
2. Run the installer (per-user install, no elevation needed). It installs into `%APPDATA%\DiscordStorage`, optionally creates Desktop/Quick Launch shortcuts, and registers the `discordstorage://` protocol handler.

### 2. Configure a Discord Bot & Private Server

1. Open the [Discord Developer Portal](https://discord.com/developers/applications) and create a **New Application**.
2. Go to the **Bot** tab:
   - Enable **Message Content Intent** under *Privileged Gateway Intents*.
   - Generate/reset and copy your **Bot Token**.
3. Go to **OAuth2 -> URL Generator**:
   - Select the `bot` scope.
   - Grant these **Bot Permissions**:
     - `Manage Channels`
     - `Manage Webhooks`
     - `View Channels` (Read Messages)
     - `Send Messages`
     - `Attach Files`
     - `Read Message History`
   - Open the generated invite URL and add the bot to a **private** Discord server you control.
4. In Discord, enable **Developer Mode** (*User Settings -> Advanced*), then:
   - Right-click your server icon -> **Copy Server ID** (`Guild ID`).
   - Create or select a server category for storage, right-click it -> **Copy Category ID** (`Category ID`).
5. Launch **DiscordStorage**, fill in **Bot Token**, **Guild ID**, and **Category ID** in **Settings**, and click **Save**.
   - The app validates the token against `GET /users/@me` and initializes the persistent metadata channel.
   - If you already have storage channels in that category from an earlier setup, click **Load files from Discord** in Settings to re-index them.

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
```

The release build outputs to `build\windows\x64\runner\Release\discordstorage.exe`.

To package the Windows installer locally with Inno Setup 6:

```powershell
& "C:\Program Files (x86)\Inno Setup 6\ISCC.exe" `
  "/DProjectRoot=$PWD" `
  "/DOutputDir=$PWD\installers" `
  "/DAppVersion=0.5.0-beta" `
  ".github\InnoSetup.iss"
```

### Automated CI/CD Pipeline

Pushing a version tag (`v*`) or triggering a manual workflow dispatch runs [`.github/workflows/release.yml`](.github/workflows/release.yml), which builds the Windows release binary, compiles the Inno Setup installer, optionally Authenticode-signs it with `signtool.exe`, generates release notes if missing, and publishes the installer asset to GitHub Releases.

---

## Diagnostics & Logging

Logs are written asynchronously as structured JSON Lines to:

```text
%APPDATA%\DiscordStorage\logs\app_logs.jsonl
```

When `app_logs.jsonl` exceeds 10 MB, it automatically rotates to `app_logs.jsonl.backup`. You can inspect logs directly inside the app via **Settings -> View Logs**, which provides:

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
- **Contact:** [contact@keremkuyucu.com.tr](mailto:contact@keremkuyucu.com.tr)
