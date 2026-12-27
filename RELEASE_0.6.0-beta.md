## 📦 Version 0.6.0-beta – New Design, Android and Multi-Device Sync

> [!IMPORTANT]
> **Update every device you use.** v0.5.0-beta and earlier overwrite the file list without merging, so an old version can remove changes made by a new one.
>
> **Android:** this version is signed with a new key. If you have an older DiscordStorage installed, uninstall it first, then install this APK and enter your bot token again. Your files on Discord are not affected.

### 🚀 New

* **Android is back.** Upload, download, preview and organize files on your phone. Requires Android 10 or newer. Choose the `universal` APK if you are not sure which one fits. `discordstorage://` share links open the app, as on Windows.
* **Several devices, one file list.** Changes made on your PC and phone at the same time, or while offline, are merged instead of overwriting each other.
* **New design.** A redesigned interface in light and dark themes, search across all folders, and a new logo.
* **Setup with only a bot token.** The app finds its channels on your server or creates them. You can switch servers in Settings.
* **Previews.** Open images and text files without saving them. Previews are cached, so opening one again does not contact Discord.
* **Transfer panel.** Uploads and downloads run in a queue with speed and remaining time, and failed ones can be retried.

### ⚡ Improved

* Files up to 20 MB are uploaded in a single message; larger files use 20 MB parts instead of 10 MB.
* An interrupted upload continues where it stopped when you pick the same file again, even after closing the app.
* All new files go to one shared channel instead of one channel per file. Files uploaded with earlier versions keep working.
* The saved file list opens immediately, without waiting for Discord.

### 🐛 Fixed

* Moving a file into a folder that already has a file with the same name no longer replaces it.
* Deleting a folder no longer loses files whose names already exist in the parent folder.
* Dropping a folder onto itself no longer removes it from the list.
* Changes made while an upload is finishing are no longer lost.

### ⚠️ Known Limits

* On Android, keep the app open during transfers; they do not continue in the background yet.
* Files are stored on Discord without encryption. Keep your server private.
