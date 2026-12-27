## 📦 Version 0.6.3-beta – Images Keep Their Metadata

> [!IMPORTANT]
> **Images uploaded with an earlier version may have lost their EXIF data** (date taken, camera, location). Discord removes it, and it cannot be restored from Discord. The picture itself is not changed. If you still have the originals, delete the images in the app and upload them again with this version.
>
> **Coming from v0.5.0-beta or earlier?** Update every device you use. Old versions overwrite the file list without merging and can remove changes made by a new one.
>
> **Android:** if your installed version is older than 0.6.0-beta, uninstall it first, then install this APK and enter your bot token again. Your files on Discord are not affected. 0.6.0-beta and later update normally.

### 🐛 Fixed

* Images no longer fail with "Hash Mismatch" after downloading. Discord removed the EXIF data from uploaded images, so the downloaded file was not identical to the original. Files sent in one message now get `.bin` added to their name on Discord, which keeps them unchanged. In the app and after downloading they have their normal name.

See also the [0.6.2-beta notes](https://github.com/KeremKuyucu/DiscordStorage/releases/tag/v0.6.2-beta) for the share link fixes and the [0.6.0-beta notes](https://github.com/KeremKuyucu/DiscordStorage/releases/tag/v0.6.0-beta) for the new design, Android support and multi-device sync.
